// Bind const-for uses and record lexical declarations for the shrink check
// before namespace type resolution. Both identities survive specialization.
#pragma once
#include "builtins.h"

namespace goose {

struct SourceBinder {
    Ast &ast;
    explicit SourceBinder(Ast &a) : ast(a) {}
    struct Binding {
        string_view name;
        int id;
        bool accessor;
        bool type;
        const Node *variable = nullptr;
        bool implicit = false;
        Call *supplier = nullptr;
        size_t forwardindex = SIZE_MAX;
    };
    vector<Binding> bindings;
    int next = 0;
    // Unchecked blocks can still have a known argument count. Record all
    // uses of each enclosing generic, including defaults and nested bodies.
    vector<SFunction *> enclosing;
    set<SFunction *> otherCallbackUse;
    vector<pair<Ident *, Call *>> ambiguousArguments;

    void NoteGenericUse(string_view name) {
        for (auto sf : enclosing)
            if (sf->generics.size() == 1 && sf->generics.front().name == name)
                otherCallbackUse.insert(sf);
    }

    bool SuppliesIt(Call *call) {
        auto id = Is<Ident>(call->callee);
        if (!id || id->expansionbinding || LookupBuiltin(GlobalLeaf(id->name))) return false;
        auto unary = [&](SFunction *sf) {
            return sf->body && sf->generics.size() == 1 && !otherCallbackUse.count(sf);
        };
        if (auto fd = Is<FnDecl>(id->lexicalbinding)) {
            for (; fd; fd = fd->previousoverload)
                if (!unary(fd->sf)) return false;
            return true;
        }
        if (id->lexicalbinding) return false;
        auto &fns = ast.LookupFunctions(id->name, id->ns);
        return !fns.empty() && all_of(fns.begin(), fns.end(), unary);
    }

    // Enclosing code sees declarations reached so far. A nested named body's
    // lexical parents also supply later siblings (§7.5).
    struct LocalFn { FnDecl *decl; bool reached; };
    vector<LocalFn> functions;
    size_t forward = 0;

    const FnDecl *FunctionBinding(string_view name) const {
        for (size_t i = functions.size(); i-- > 0;)
            if ((functions[i].reached || i < forward) && functions[i].decl->sf->name == name)
                return functions[i].decl;
        return nullptr;
    }

    Binding Find(string_view name, bool type = false) {
        for (auto i = bindings.rbegin(); i != bindings.rend(); ++i)
            if (i->name == name && (!type || i->type) &&
                (i->forwardindex == SIZE_MAX || i->forwardindex < forward)) return *i;
        return { name, 0, false, false };
    }
    // Runtime variables/functions hide expression and accessor uses, but
    // do not hide type parameters in type positions (as for normal generics).
    void Hide(string_view name, bool type = false, const Node *variable = nullptr, bool implicit = false) {
        bindings.push_back({ name, 0, false, type, variable, implicit });
    }
    struct Scope {
        SourceBinder &b;
        size_t base;
        Scope(SourceBinder &b) : b(b), base(b.bindings.size()) {}
        ~Scope() { b.bindings.resize(base); }
    };

    void Type(TypeExpr *t) {
        if (!t) return;
        switch (t->kind) {
            case TY_UNRESOLVED: case TY_GENERIC: {
                NoteGenericUse(t->named->name);
                auto b = Find(t->named->name, true);
                if (b.id) {
                    t->kind = TY_GENERIC;
                    t->named->expansionbinding = b.id;
                }
                for (auto a : t->named->args) Type(a);
                break;
            }
            case TY_ARRAY: Type(t->arr->sub); Walk(t->arr->sizeexpr); break;
            case TY_SLICE: Type(t->sub); break;
            case TY_REF: Type(t->ref->sub); break;
            case TY_VARIANT: Type(t->var->adt); break;
            case TY_FN:
                for (auto a : t->fn->args) Type(a);
                for (auto r : t->fn->rets) Type(r);
                break;
            default: break;
        }
    }
    void Inits(vector<FieldInit> &inits) {
        for (auto &fi : inits) {
            auto b = Find(fi.name);
            if (b.accessor) fi.expansionbinding = b.id;
            Walk(fi.val);
        }
    }
    // A pattern's names bind as uses do: a variants<E> binding names its
    // variant there (cloning substitutes the variant's name).
    void Arms(vector<MatchArm> &arms) {
        for (auto &a : arms) {
            if (a.expansion) { Walk(a.expansion); continue; }
            for (auto &p : a.pat.items) { Walk(p.lo); Walk(p.hi); }
            Scope scope(*this);
            Hide(a.pat.binder, false, a.body); Walk(a.body);
        }
    }
    void Function(SFunction *sf) {
        Scope scope(*this);
        enclosing.push_back(sf);
        auto previous = forward;
        forward = functions.size();
        Hide(sf->name, false, Find(sf->name).variable);
        for (auto &g : sf->generics) Hide(g.name, true, sf->body);
        for (auto &g : sf->generics) Type(g.bound);
        // Parameters hide enclosing expansion bindings throughout the signature.
        for (auto &p : sf->params) Hide(p.name, false, sf->body);
        for (auto &p : sf->params) { Type(p.type); Walk(p.defaultval); }
        Type(sf->yieldtype);
        Type(sf->receivetype);
        for (auto t : sf->rets) Type(t);
        Walk(sf->body);
        forward = previous;
        enclosing.pop_back();
    }
    // An implicit it may be a runtime argument or a function from outside
    // a zero-argument block. Ordinary parameters cannot receive functions:
    // only the leftover generics of a call can (§7.6).
    bool MayTakeFunctionArgument(Call *c) {
        auto id = Is<Ident>(c->callee);
        if (!id || id->expansionbinding) return true;
        auto builtin = LookupBuiltin(GlobalLeaf(id->name));
        if (builtin && builtin->kind != B_PRINT && builtin->kind != B_STR && builtin->kind != B_ASSERT)
            return true;
        if (auto fd = Is<FnDecl>(id->lexicalbinding)) {
            for (; fd; fd = fd->previousoverload)
                if (!fd->sf->generics.empty()) return true;
            return false;
        }
        if (id->lexicalbinding) return true;  // A generic callee.
        auto &fns = ast.LookupFunctions(id->name, id->ns);
        if (fns.empty()) return !builtin;
        return any_of(fns.begin(), fns.end(), [](SFunction *sf) { return !sf->generics.empty(); });
    }

    Ident *AmbiguousIt(Node *n) {
        auto id = Is<Ident>(n);
        return id && id->name == "it" && Is<FnDecl>(id->lexicalbinding) && Find("it").implicit
                   ? id : nullptr;
    }

    void Walk(Node *n, Call *parent = nullptr) {
        if (!n) return;
        if (auto cf = Is<ConstFor>(n)) {
            for (auto t : cf->types) Type(t);
            for (auto c : cf->constants) Walk(c);
            Scope scope(*this);
            for (size_t i = 0; i < cf->names.size(); i++) {
                auto id = ++next;
                cf->bindings.push_back(id);
                bindings.push_back({ cf->names[i], id, cf->source == ES_FIELDS && i == 1, true });
            }
            Walk(cf->body);
            Inits(cf->inits);
            Arms(cf->arms);
            return;
        }
        if (auto ci = Is<ConstIf>(n)) {
            // Conditions bind in the enclosing scope; each body is a scope
            // of its own (the Block case).
            for (auto &br : ci->branches) {
                Walk(br.cond);
                Walk(br.body);
                Inits(br.inits);
                Arms(br.arms);
            }
            return;
        }
        if (auto q = Is<ConstQuery>(n)) {
            // has_default<A> names an accessor binding; any other name stays
            // unbound, which the check diagnoses.
            if (q->query == Q_HAS_DEFAULT) {
                auto b = Find(q->name);
                if (b.accessor) n->expansionbinding = b.id;
            }
            for (auto t : q->types) Type(t);
            return;
        }
        if (auto b = Is<Block>(n)) {
            Scope scope(*this);
            auto base = functions.size();
            unordered_map<string_view, FnDecl *> lastoverload;
            for (auto st : b->stmts) {
                if (auto fd = Is<FnDecl>(st)) {
                    auto &last = lastoverload[fd->sf->name];
                    fd->previousoverload = last;
                    last = fd;
                    // A sibling is visible inside a named body, even if a const-for
                    // parameter outside this block has the same name.
                    bindings.push_back({ fd->sf->name, 0, false, false, fd, false, nullptr,
                                         functions.size() });
                    functions.push_back({ fd, false });
                }
            }
            auto nextfn = base;
            for (auto st : b->stmts) {
                Walk(st);
                if (auto vd = Is<VarDecl>(st)) for (auto name : vd->names) Hide(name, false, vd);
                if (auto fd = Is<FnDecl>(st)) {
                    functions[nextfn++].reached = true;
                    Hide(fd->sf->name, false, fd);
                }
            }
            Walk(b->tail);
            functions.resize(base);
            return;
        }
        if (auto fd = Is<FnDecl>(n)) { Function(fd->sf); return; }
        if (auto fv = Is<FunVal>(n)) {
            Scope scope(*this);
            // A zero-argument invocation does not create an implicit it.
            if (!fv->explicit_params) {
                Hide("it", false, Find("it").variable, true);
                bindings.back().supplier = parent && parent->trailing == fv ? parent : nullptr;
            }
            for (auto &p : fv->params) Hide(p.name, false, fv);
            for (auto &p : fv->params) Type(p.type);
            Walk(fv->body);
            return;
        }
        if (auto fl = Is<ForLoop>(n)) {
            Type(fl->vartype); Type(fl->idxtype); Walk(fl->iter);
            Scope scope(*this);
            Hide(fl->var, false, fl); Hide(fl->idxvar, false, fl); Walk(fl->body);
            return;
        }
        if (auto m = Is<MatchExpr>(n)) {
            Walk(m->scrutinee);
            Arms(m->arms);
            return;
        }
        if (auto id = Is<Ident>(n)) {
            if (!parent || parent->callee != n || parent->args.size() != 1 || parent->trailing)
                NoteGenericUse(id->name);
            auto binding = Find(id->name);
            n->expansionbinding = binding.id;
            id->lexicalbinding = binding.variable ? binding.variable : FunctionBinding(id->name);
        }
        if (auto d = Is<Dot>(n)) {
            if (d->enumtype) { Type(d->enumtype); return; }
            auto b = Find(d->name);
            if (b.accessor) n->expansionbinding = b.id;
        }
        if (auto sl = Is<StructLit>(n)) { Type(sl->type); Inits(sl->inits); return; }
        if (auto vd = Is<VarDecl>(n)) {
            Type(vd->type);
            Scope scope(*this);
            for (size_t i = 0; i < vd->inits.size(); ++i) {
                Walk(vd->inits[i]);
                // CheckVarDecl installs each ordinary binding after its
                // initializer, hiding even an outer const-for parameter.
                if (i + 1 < vd->inits.size() && i < vd->names.size())
                    Hide(vd->names[i], false, vd);
            }
            return;
        }
        if (auto c = Is<Call>(n)) {
            for (auto t : c->tyargs) Type(t);
            c->Children([&](Node *child) { Walk(child, c); });
            for (auto arg : c->args) {
                if (auto id = AmbiguousIt(arg)) {
                    if (!MayTakeFunctionArgument(c)) id->lexicalbinding = nullptr;
                    else if (auto supplier = Find("it").supplier)
                        ambiguousArguments.emplace_back(id, supplier);
                }
            }
            return;
        }
        if (auto c = Is<AsCast>(n)) Type(c->type);
        if (auto sd = Is<StructDecl>(n)) {
            for (auto &f : sd->st->fields) { Type(f.type); Walk(f.defaultval); }
        }
        if (auto ed = Is<EnumDecl>(n)) {
            for (auto &v : ed->en->variants)
                for (auto &f : v.fields) { Type(f.type); Walk(f.defaultval); }
        }
        if (auto ad = Is<AliasDecl>(n)) Type(ad->al->type);
        n->Children([&](Node *ch) {
            Walk(ch);
            if (Is<Binary>(n) || Is<Unary>(n))
                if (auto id = AmbiguousIt(ch)) id->lexicalbinding = nullptr;
        });
    }
};

inline void BindSourceNames(Ast &ast) {
    SourceBinder binder(ast);
    for (auto n : ast.topdecls) binder.Walk(n);
    // Resolve after all source bodies, including forward declarations, have
    // been visited. A forwarded callback or any zero-argument invocation
    // leaves the outer function among the possible captures.
    for (auto [id, call] : binder.ambiguousArguments)
        if (binder.SuppliesIt(call)) id->lexicalbinding = call->trailing;
}

} // namespace goose

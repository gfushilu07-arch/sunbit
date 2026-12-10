// Count table entries in the main SQLite database using its read-only C API.
import ffi;
import os;

extern "sqlite3" {
    fn sqlite3_libversion_number() -> i32;
    fn sqlite3_open_v2(path: const u8&, db: u64&, flags: i32, vfs: u64) -> i32;
    fn sqlite3_errmsg(db: u64) -> u64;
    fn sqlite3_close(db: u64) -> i32;
    fn sqlite3_prepare_v2(db: u64, sql: const u8&, size: i32, stmt: u64&, tail: u64) -> i32;
    fn sqlite3_step(stmt: u64) -> i32;
    fn sqlite3_column_int64(stmt: u64, column: i32) -> i64;
    fn sqlite3_finalize(stmt: u64) -> i32;
}

const query = "SELECT count(*) FROM main.sqlite_master WHERE type='table' AND name NOT GLOB 'sqlite_*'\0";
const usage = "usage: dbtables FILE | --sqlite-version\n";
const sqlite_readonly: i32 = 1;
const sqlite_row:      i32 = 100;
const sqlite_done:     i32 = 101;

fn report_error(action: const u8[:], code: i32, db: u64) {
    // Copy the SQLite-owned message while the connection and its error are live.
    if db != 0 {
        write_stderr(str("dbtables: ", action, " (SQLite ", code, "): ", ffi::cstr(sqlite3_errmsg(db)), "\n"));
    } else {
        write_stderr(str("dbtables: ", action, " (SQLite ", code, ")\n"));
    }
}

fn count_tables(db: u64, total: i64&) -> bool {
    var stmt: u64 = 0;
    let prepared = sqlite3_prepare_v2(db, query[0], -1, stmt, 0);
    if prepared != 0 {
        report_error("cannot prepare query", prepared, db);
        return false;
    }
    var status = sqlite3_step(stmt);
    var complete = false;
    if status == sqlite_row {
        total = sqlite3_column_int64(stmt, 0);
        status = sqlite3_step(stmt);
        complete = status == sqlite_done;
    }
    if !complete { report_error("cannot read count", status, db); }
    let finalized = sqlite3_finalize(stmt);
    if complete && finalized != 0 {
        report_error("cannot finalize query", finalized, db);
        return false;
    }
    return complete;
}

fn finish_output() {
    if !flush_stdout_checked() {
        write_stderr("dbtables: cannot write stdout\n");
        exit(1);
    }
}

fn main() {
    let argv = args();
    if argv.len != 2 { write_stderr(usage); exit(2); }
    if argv[1] == "--help" { write_stdout(usage); finish_output(); return; }
    if argv[1] == "--sqlite-version" {
        print(sqlite3_libversion_number());
        finish_output();
        return;
    }
    if argv[1].len == 0 { write_stderr(usage); exit(2); }
    var path: u8[>..] = [];
    // Treat SQLite's special relative names as literal paths on disk.
    if argv[1] == ":memory:" || starts_with(argv[1], "file:") { path.append("./"); }
    path.append(argv[1]);
    path.append("\0");
    var db: u64 = 0;
    let opened = sqlite3_open_v2(path[0], db, sqlite_readonly, 0);
    if opened != 0 {
        report_error("cannot open file", opened, db);
        if db != 0 { sqlite3_close(db); }
        exit(1);
    }
    var total: i64 = 0;
    let ok = count_tables(db, total);
    let closed = sqlite3_close(db);
    if closed != 0 { report_error("cannot close file", closed, db); }
    if !ok || closed != 0 { exit(1); }
    print(total);
    finish_output();
}

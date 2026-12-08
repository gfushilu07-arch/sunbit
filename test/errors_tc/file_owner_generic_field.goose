import file;

// error: a resource cannot be stored in this location
struct Holder<T> { value: T }
fn generic(files: Holder<linear file::Writer>) {}

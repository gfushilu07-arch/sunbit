import file;

// error: the native file resource bridge is private
extern fn raw_kind(code: i64) -> i64 = "gs_file_errno_kind";

fn main() { print(raw_kind(0)); }

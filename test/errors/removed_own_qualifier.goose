// error: the own type qualifier was removed
import file;
fn close(r: own file::Reader) { file::close(take r); }
fn main() {}

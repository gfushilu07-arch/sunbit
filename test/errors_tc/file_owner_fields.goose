import file;

struct CopyFiles { input: linear file::Reader, output: linear file::Writer }
// error: resource files leaves its scope without being consumed or closed
fn pair(files: CopyFiles) {}

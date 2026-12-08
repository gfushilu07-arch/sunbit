import file;

// error: a resource cannot be stored in this location
struct CopyFiles { input: linear file::Reader, output: linear file::Writer }
fn pair(files: CopyFiles) {}

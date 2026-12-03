import file;

// error: a resource cannot be stored in this location
struct CopyFiles { input: own file::Reader, output: own file::Writer }
fn pair(files: CopyFiles) {}

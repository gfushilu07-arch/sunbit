import io;

// error: the asynchronous I/O driver is private
extern fn token() -> u64 = "gs_uv_stop_token";

// error: the asynchronous I/O driver is private
fn internal() { io::submit_stop(0); }

fn main() { print(token()); internal(); }

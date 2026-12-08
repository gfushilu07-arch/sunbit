// Executor-local TCP listeners and connected sockets. Each transfer uses a direct await.
namespace net;
import io;
import task;

struct Address { family: u8 = 4, bytes: u8[16] = [0; 16], port: u16 = 0, scope: u32 = 0 }
struct Listener { domain: u64, ticket: u64 }
struct Socket { domain: u64, ticket: u64 }
enum OpenResult<T> { Opened { value: T }, OpenError { code: i64 } }
enum Progress { Known { count: i64 }, Unknown }
enum WriteResult { Written { count: i64 }, WriteError { code: i64, progress: Progress } }

fn ipv4(a: u8, b: u8, c: u8, d: u8, port: u16) -> Address {
    var addr = Address { port: port };
    addr.bytes[0] = a; addr.bytes[1] = b; addr.bytes[2] = c; addr.bytes[3] = d;
    return addr;
}
fn loopback(port: u16) -> Address { return ipv4(127, 0, 0, 1, port); }
fn ipv6(bytes: u8[16], port: u16, scope: u32 = 0) -> Address {
    return Address { family: 6, bytes: bytes, port: port, scope: scope };
}

// Operation tags follow gs_net_kind in the host ABI.
const LISTEN:   u8 = 0;
const ACCEPT:   u8 = 1;
const CONNECT:  u8 = 2;
const READ:     u8 = 3;
const WRITE:    u8 = 4;
const SHUTDOWN: u8 = 5;

extern fn backend() -> u64 = "gs_uv_backend_token";
extern fn start_address(driver: u64, kind: u8, family: u8, bytes: const u8[:], port: u16, scope: u32, backlog: i64) = "gs_net_start_address";
extern fn start_socket(driver: u64, kind: u8, domain: u64, id: u64, bytes: const u8[:], count: i64) = "gs_net_start_socket";
extern fn status() -> i64 = "gs_net_status";
extern fn claim() -> u64 = "gs_net_take";
extern fn finish(unknown: u8&) -> i64 = "gs_net_finish";
extern fn collect(bytes: u8[4096]&) -> i64 = "gs_io_read_take";
extern fn write_delivered() = "gs_net_write_delivered";
extern fn native_close(domain: u64, id: u64) = "gs_net_close";
extern fn local(domain: u64, id: u64, family: u8&, bytes: u8[16]&, port: u16&, scope: u32&) -> i64 = "gs_net_local";

async fn listening(addr: Address, backlog: i64) -> i64 {
    start_address(backend(), LISTEN, addr.family, addr.bytes, addr.port, addr.scope, backlog);
    await task::io_wait();
    return status();
}
fn listen(addr: Address, backlog: i64 = 64) { return listening(addr, backlog); }

async fn connecting(addr: Address) -> i64 {
    start_address(backend(), CONNECT, addr.family, addr.bytes, addr.port, addr.scope, 0);
    await task::io_wait();
    return status();
}
fn connect(addr: Address) { return connecting(addr); }

async fn accepting(domain: u64, id: u64) -> i64 {
    start_socket(backend(), ACCEPT, domain, id, "", 0);
    await task::io_wait();
    return status();
}
fn accept(listener: const Listener&) { return accepting(listener.domain, listener.ticket); }

fn finish_listener(code: i64) -> OpenResult<linear Listener> {
    let id = claim();
    if id == 0 { return OpenResult<linear Listener>.OpenError { code: code }; }
    return OpenResult<linear Listener>.Opened { value: Listener { domain: task::domain(), ticket: id } };
}
fn finish_socket(code: i64) -> OpenResult<linear Socket> {
    let id = claim();
    if id == 0 { return OpenResult<linear Socket>.OpenError { code: code }; }
    return OpenResult<linear Socket>.Opened { value: Socket { domain: task::domain(), ticket: id } };
}

fn close(listener: linear Listener) { native_close(listener.domain, listener.ticket); }
fn close(socket: linear Socket) { native_close(socket.domain, socket.ticket); }

fn local_addr(listener: const Listener&) -> Address {
    var addr = Address {};
    if local(listener.domain, listener.ticket, addr.family, addr.bytes, addr.port, addr.scope) < 0 { addr.family = 0; }
    return addr;
}

async fn reading(domain: u64, id: u64, max: i64) -> io::ReadResult {
    start_socket(backend(), READ, domain, id, "", max);
    await task::io_wait();
    var bytes: u8[4096] = [0; 4096];
    let n = collect(bytes);
    if n < 0 { return io::ReadResult.ReadError { code: n }; }
    if n == 0 { return io::ReadResult.Eof; }
    return io::ReadResult.Data { len: n, bytes: bytes };
}
fn read_some(socket: const Socket&, max: i64 = 4096) { return reading(socket.domain, socket.ticket, max); }

struct Payload { bytes: u8[4096] = [0; 4096], size: i64 }
async fn writing(domain: u64, id: u64, payload: Payload) -> WriteResult {
    start_socket(backend(), WRITE, domain, id, payload.bytes, payload.size);
    await task::io_wait();
    var unknown: u8 = 0;
    let n = finish(unknown);
    if n >= 0 { return WriteResult.Written { count: n }; }
    if unknown != 0 { return WriteResult.WriteError { code: n, progress: Progress.Unknown }; }
    return WriteResult.WriteError { code: n, progress: Progress.Known { count: 0 } };
}
fn write_some(socket: const Socket&, bytes: const u8[:]) {
    var copy = Payload { size: bytes.len };
    if bytes.len <= 4096 { for i in bytes.len { copy.bytes[i] = bytes[i]; } }
    return writing(socket.domain, socket.ticket, copy);
}

async fn shutting_down(domain: u64, id: u64) -> i64 {
    start_socket(backend(), SHUTDOWN, domain, id, "", 0);
    await task::io_wait();
    var unknown: u8 = 0;
    return finish(unknown);
}
fn shutdown_write(socket: const Socket&) { return shutting_down(socket.domain, socket.ticket); }

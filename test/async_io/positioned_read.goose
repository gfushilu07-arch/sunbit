import file;
import io;
import os;
import task;
import time;

var path: u8[>..] = "gs_async_offsets_";

async fn probe(reader: linear file::Reader) -> i64 {
    defer file::close(take reader);
    match await io::read_at(reader, 3, 2) {
        Data chunk => print("offset ", chunk.len, " ", chunk.bytes[0], " ", chunk.bytes[1]),
        _ => { return -1; },
    }
    match await io::read_at(reader, 20) {
        Eof => print("eof"),
        _ => { return -2; },
    }
    match await io::read_at(reader, -1) {
        ReadError e => print("invalid offset ", e.code < 0),
        _ => { return -3; },
    }
    match await io::read_at(reader, 0, 4097) {
        ReadError e => print("invalid size ", e.code < 0),
        _ => { return -4; },
    }
    var headbyte: i64 = -5;
    {
        var first: u8[>..] = [];
        if file::read_into(reader, first, 1) == 1 { headbyte = first[0]; }
    }
    return headbyte;
}

async fn expire(reader: linear file::Reader) -> i64 {
    defer file::close(take reader);
    async scope g until time::after_ms(1) {
        match await io::read_at(reader, 0) {
            Data chunk => { return chunk.len; },
            _ => { return -1; },
        }
    }
    return -2;
}

fn main() {
    format_uint(path, random_seed());
    assert(write_file(path, "abcdef"));
    for i in 2 {
        match file::open_reader(path) {
            Opened r => { print(task::run(probe(take r), 0, 0, i as u32)); },
            OpenError code => print(code),
        }
    }
    match file::open_reader(path) {
        Opened r => print(task::run_virtual(expire(take r))),
        OpenError code => print(code),
    }
    assert(delete_file(path));
}

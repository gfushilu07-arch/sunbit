import task;
import time;

// error: task::select requires readiness tickets or a fixed array of tickets
async fn effect() {
    let which = await task::select(time::sleep_ms(1));
}

// error: readiness tickets must come from an observable operation
fn forge() { let t = task::Ready { kind: 2, domain: 1, ticket: 1, at: 0 }; }

// error: readiness ticket fields are private to the task executor
fn modify() { var t = time::ready_at(time::after_ms(1)); t.kind = 2; }

// error: task wait tickets are created by the executor
async fn arm() { let w: task::Wait = task::Wait.Selection { ticket: 0 }; await w; }

struct Envelope { choices: task::Ready[2] }

// error: task::Ready is an executor ticket without a portable byte image
fn decode(data: const u8[:]) { let values = from_bytes<Envelope[>..]>(data); }

// error: task::Wait is an executor ticket without a portable byte image
fn decode_events(data: const u8[:]) { let values = from_bytes<task::Wait[>..]>(data); }

// error: task::Ready is an executor ticket without a portable byte image
fn encode(t: task::Ready) { let values = [t]; let data = to_bytes(values); }

// error: readiness tickets must come from an observable operation
fn zero() { let envelope = default<Envelope>(); }

// error: task wait tickets are created by the executor
fn default_event() { let event = default<task::Wait.Selection>(); }

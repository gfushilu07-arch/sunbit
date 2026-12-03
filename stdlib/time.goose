import task;
namespace time;

// Instants are nanoseconds on the current executor's monotonic clock.
fn now_ns() -> i64 { return task::clock_now(); }
fn after_ms(delay: i64) -> task::Instant { return task::Instant { ns: task::after_ms(delay) }; }
fn sleep_ms(delay: i64) -> task::Wait { return task::timer(delay); }
fn ready_at(instant: task::Instant) -> task::Ready { return task::ready_time(instant); }

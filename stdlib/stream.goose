import task;
namespace stream;

// Only the task which registered the producer can request an item or close it.
fn next<Y, R>(s: const task::Stream<Y, R>&) { return task::next_stream<Y, R>(s.ticket); }
fn close<Y, R>(s: task::Stream<Y, R>) { return task::close_stream(s.ticket); }

// SPDX-License-Identifier: MIT
import Darwin
import Synchronization

let counter = Mutex(0)
let atomicCounter = Atomic<Int>(0)

let worker: @convention(c) (UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer? = { _ in
    for _ in 0..<2_000 {
        counter.withLock { $0 += 1 }
        atomicCounter.wrappingAdd(1, ordering: .relaxed)
    }
    return nil
}

var workers = [pthread_t?](repeating: nil, count: 4)
for index in workers.indices {
    precondition(pthread_create(&workers[index], nil, worker, nil) == 0)
}
for thread in workers {
    precondition(pthread_join(thread, nil) == 0)
}
precondition(counter.withLock { $0 } == 8_000)
precondition(counter.withLockIfAvailable { $0 } == 8_000)
precondition(atomicCounter.load(ordering: .relaxed) == 8_000)
let exchange = atomicCounter.compareExchange(expected: 8_000, desired: 42, ordering: .acquiringAndReleasing)
precondition(exchange.exchanged && exchange.original == 8_000)
precondition(atomicCounter.load(ordering: .acquiring) == 42)
print("Synchronization mutex and atomic operations passed")

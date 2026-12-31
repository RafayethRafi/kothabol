#include "sample_ring.h"
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>

struct sample_ring {
    float *samples;
    size_t mask;
    _Atomic uint64_t written, taken, dropped;
    _Atomic float peak;
};

sample_ring *sample_ring_new(size_t capacity) {
    size_t size = 1024;
    while (size < capacity) size *= 2;
    sample_ring *ring = calloc(1, sizeof *ring);
    if (ring == NULL) return NULL;
    ring->samples = calloc(size, sizeof(float));
    if (ring->samples == NULL) {
        free(ring);
        return NULL;
    }
    ring->mask = size - 1;
    return ring;
}

void sample_ring_free(sample_ring *ring) {
    if (ring == NULL) return;
    free(ring->samples);
    free(ring);
}

void sample_ring_write(sample_ring *ring, const float *samples, size_t count, size_t stride) {
    uint64_t written = atomic_load_explicit(&ring->written, memory_order_relaxed);
    uint64_t taken = atomic_load_explicit(&ring->taken, memory_order_acquire);
    size_t room = ring->mask + 1 - (size_t)(written - taken);
    size_t fits = count < room ? count : room;
    float peak = 0;
    for (size_t i = 0; i < fits; i++) {
        float sample = samples[i * stride];
        ring->samples[(written + i) & ring->mask] = sample;
        if (fabsf(sample) > peak) peak = fabsf(sample);
    }
    atomic_store_explicit(&ring->written, written + fits, memory_order_release);
    if (fits < count) atomic_fetch_add_explicit(&ring->dropped, count - fits, memory_order_relaxed);
    // a reader that takes the peak in between loses one step of a level meter at most
    if (peak > atomic_load_explicit(&ring->peak, memory_order_relaxed)) {
        atomic_store_explicit(&ring->peak, peak, memory_order_relaxed);
    }
}

size_t sample_ring_read(sample_ring *ring, float *samples, size_t count) {
    uint64_t taken = atomic_load_explicit(&ring->taken, memory_order_relaxed);
    uint64_t written = atomic_load_explicit(&ring->written, memory_order_acquire);
    size_t ready = (size_t)(written - taken);
    if (count > ready) count = ready;
    for (size_t i = 0; i < count; i++) samples[i] = ring->samples[(taken + i) & ring->mask];
    atomic_store_explicit(&ring->taken, taken + count, memory_order_release);
    return count;
}

void sample_ring_clear(sample_ring *ring) {
    atomic_store_explicit(&ring->taken, atomic_load_explicit(&ring->written, memory_order_acquire), memory_order_release);
    atomic_store_explicit(&ring->peak, 0, memory_order_relaxed);
}

uint64_t sample_ring_written(const sample_ring *ring) { return atomic_load_explicit(&ring->written, memory_order_acquire); }
uint64_t sample_ring_dropped(const sample_ring *ring) { return atomic_load_explicit(&ring->dropped, memory_order_relaxed); }
float sample_ring_take_peak(sample_ring *ring) { return atomic_exchange_explicit(&ring->peak, 0, memory_order_relaxed); }

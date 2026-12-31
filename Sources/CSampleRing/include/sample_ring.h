// Takes samples from one audio callback to one reader. Writing never waits, allocates or calls the system, as an audio
// callback must not. What does not fit is dropped and counted.
#ifndef SAMPLE_RING_H
#define SAMPLE_RING_H
#include <stddef.h>
#include <stdint.h>

typedef struct sample_ring sample_ring;

// room for at least `capacity` samples; NULL without memory
sample_ring *_Nullable sample_ring_new(size_t capacity);
void sample_ring_free(sample_ring *_Nullable ring);

// writer: one channel of interleaved or separate samples (`stride`: distance between two samples of it)
void sample_ring_write(sample_ring *_Nonnull ring, const float *_Nonnull samples, size_t count, size_t stride);

// reader: takes up to `count` samples, returns how many
size_t sample_ring_read(sample_ring *_Nonnull ring, float *_Nonnull samples, size_t count);
// reader: forgets everything written so far
void sample_ring_clear(sample_ring *_Nonnull ring);

// any thread: samples written since the start, and dropped; the loudest sample since the last call
uint64_t sample_ring_written(const sample_ring *_Nonnull ring);
uint64_t sample_ring_dropped(const sample_ring *_Nonnull ring);
float sample_ring_take_peak(sample_ring *_Nonnull ring);
#endif

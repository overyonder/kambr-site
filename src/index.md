<section class="home-intro">
<div class="home-copy">
<a class="family" href="https://archivist.over-yonder.tech/">Built for Archivist</a>
<h1>Kambr checks your SIMD code at compile time.</h1>
<p>Kambr is a language for SIMD kernels. The compiler emits vector instructions or points to the operation it can’t vectorise. Mark scalar work with <code>slow</code>.</p>
<ul class="link-row">
<li><a class="link-button primary" href="/docs/playground/">Try the playground</a></li>
<li><a class="link-button" href="/docs/">Read the docs</a></li>
</ul>
</div>
<img class="fjord" src="{{asset:images/aurora.png}}" alt="A longship under the northern lights with Kambr’s comb on its sail" width="680" height="336">
</section>

<section class="home-proof" aria-labelledby="scalar-and-vector-instructions-in-one-loop">
<div>
<h2 id="scalar-and-vector-instructions-in-one-loop">Four checksums in one pass</h2>
<p>We built <a href="https://archivist.over-yonder.tech/hashing">Hashr</a> to identify game files as Archivist unpacks them. While MD5 waits for one addition, the CPU can work on SHA-1 or SHA-256.</p>
<p>Kambr’s x86 scheduler cut CPU time by <strong>22%</strong> just by reordering the instructions.</p>
<p><a href="/docs/playground/#lesson-13">Try both schedules in lesson 13</a> · <a href="/docs/comparisons/#four-checksums-in-one-pass">See the benchmark</a></p>
</div>
<figure class="checksum-chart">
<figcaption>CPU time for 64 MiB <span>Lower is better</span></figcaption>
<div><span>Kambr, source order</span><b>97.1 ms</b><svg viewBox="0 0 1000 7" preserveAspectRatio="none" aria-hidden="true"><rect width="971" height="7" rx="2"/></svg></div>
<div><span>Hashr in Odin</span><b>90.5 ms</b><svg viewBox="0 0 1000 7" preserveAspectRatio="none" aria-hidden="true"><rect width="905" height="7" rx="2"/></svg></div>
<div><span>Hand-scheduled assembly</span><b>78.9 ms</b><svg viewBox="0 0 1000 7" preserveAspectRatio="none" aria-hidden="true"><rect width="789" height="7" rx="2"/></svg></div>
<div><span>Kambr, interleaved</span><b>76.0 ms</b><svg viewBox="0 0 1000 7" preserveAspectRatio="none" aria-hidden="true"><rect width="760" height="7" rx="2"/></svg></div>
<p>Ryzen 7 5800X3D · one thread · median of 21 runs</p>
</figure>
</section>

## Checked vectorisation

Suppose we need square roots of a column of numbers, with zero for the negative cases. Each button below controls one lane.

<figure class="root-demo">
<figcaption><strong>safe_root</strong> <span>AVX2 · 8 × f32</span></figcaption>
<p>Take each square root. Return zero for negative inputs.</p>
<div class="lanes">
<div class="lane"><button type="button" aria-label="Lane 1, input 16" disabled>16</button><span aria-hidden="true">√</span><output aria-label="Lane 1 result">4</output></div>
<div class="lane masked"><button type="button" aria-label="Lane 2, input -9" disabled>−9</button><span aria-hidden="true">–</span><output aria-label="Lane 2 result">0</output></div>
<div class="lane"><button type="button" aria-label="Lane 3, input 25" disabled>25</button><span aria-hidden="true">√</span><output aria-label="Lane 3 result">5</output></div>
<div class="lane"><button type="button" aria-label="Lane 4, input 0" disabled>0</button><span aria-hidden="true">√</span><output aria-label="Lane 4 result">0</output></div>
<div class="lane masked"><button type="button" aria-label="Lane 5, input -4" disabled>−4</button><span aria-hidden="true">–</span><output aria-label="Lane 5 result">0</output></div>
<div class="lane"><button type="button" aria-label="Lane 6, input 36" disabled>36</button><span aria-hidden="true">√</span><output aria-label="Lane 6 result">6</output></div>
<div class="lane masked"><button type="button" aria-label="Lane 7, input -1" disabled>−1</button><span aria-hidden="true">–</span><output aria-label="Lane 7 result">0</output></div>
<div class="lane"><button type="button" aria-label="Lane 8, input 49" disabled>49</button><span aria-hidden="true">√</span><output aria-label="Lane 8 result">7</output></div>
</div>
<div class="lane-controls" hidden><span>Tap a number to toggle its mask.</span><button type="button">Reset</button></div>
</figure>

Here’s the loop in C.

```c
#include <math.h>
#include <stddef.h>

void safe_root_c(const float *values, float *roots, size_t count)
{
    for (size_t i = 0; i < count; ++i) {
        if (values[i] >= 0.0f)
            roots[i] = sqrtf(values[i]);
        else
            roots[i] = 0.0f;
    }
}
```

The GCC 14.3 compiler optimises this into a vector loop for AVX2. However, a similar loop using another maths function doesn't fare so well:

```c
void sin_array_scalar(const float *input, float *output, size_t count)
{
    for (size_t i = 0; i < count; ++i)
        output[i] = sinf(input[i]);
}
```

The C compiler can still produce a binary from this, but in this case the loop ends up using the scalar sinf library function once for each element. The build succeeds nonetheless, so you'd need to check the vectorisation diagnostics or the assembly output to see the work had degenerated to scalar.

The Kambr build system enforces the vector requirement in the compilation step:

<!-- kambr-check: reject "call to 'sin' is not supported by native scratch lowering" -->
```kambr
scratch reject_sin(values: f32s) -> f32s:
  | result <| sin(values)
  result
```

```text
$ kambrc --verify-native --target x86-avx2 demo/soa-proof/kambr/reject_sin.kambr
native lowering: call to 'sin' is not supported by native scratch lowering
```

In this case the profile doesn't have any vector lowering for the operation, so it stops at the offending line before the scalar loop makes it into the application.

### Explicit SIMD

The next logical step is to expand out the vector operations. For the square-root loop, the AVX2 intrinsics in C reveal the register width, lane mask, loads, stores and the need for a separate memory mask for the partial vector:

```c
#include <immintrin.h>
#include <stddef.h>

static __m256 safe_root_rack(__m256 value)
{
    const __m256 zero = _mm256_setzero_ps();
    const __m256 valid = _mm256_cmp_ps(value, zero, _CMP_GE_OQ);
    const __m256 input = _mm256_and_ps(valid, value);
    return _mm256_and_ps(valid, _mm256_sqrt_ps(input));
}

void safe_root_avx2(const float *values, float *roots, size_t count)
{
    size_t i = 0;
    for (; count - i >= 8; i += 8) {
        const __m256 value = _mm256_loadu_ps(values + i);
        _mm256_storeu_ps(roots + i, safe_root_rack(value));
    }
    if (i < count) {
        const __m256i lanes = _mm256_setr_epi32(0, 1, 2, 3, 4, 5, 6, 7);
        const __m256i remaining = _mm256_set1_epi32((int)(count - i));
        const __m256i active = _mm256_cmpgt_epi32(remaining, lanes);
        const __m256 value = _mm256_maskload_ps(values + i, active);
        _mm256_maskstore_ps(roots + i, active, safe_root_rack(value));
    }
}
```

[ISPC](https://ispc.github.io/ispc.html) provides a parallel loop, taking care of the lanes for us and using a C-family syntax so the array indices and statements are similar:

```c
export void safe_roots(uniform float values[],
                       uniform float roots[],
                       uniform int count)
{
    foreach (i = 0 ... count) {
        float value = values[i];
        roots[i] = value >= 0.0f ? sqrt(value) : 0.0f;
    }
}
```

In Kambr we specify which lanes are valid and how to compute them. The profile will figure out the width, and the compiler will take care of the loads, stores and tail:

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
pack Samples {
  f32: value;
}

tine #valid(values: f32s) means values >= <0.0>

comb safe_root(values: f32s) -> f32s:
  through #valid(values) into rooted:
    sqrt(values)
  sweep:
    | #valid(values) => rooted
    | #valid(values) gaps => <0.0>

run roots(input: stack Samples, output: stack Samples) -> stack Samples:
  output with { value: safe_root(input.value) }
```

### A polynomial sine

If our angles stay between −0.5 and 0.5 radians, we can approximate sine
with a ninth-degree polynomial. It uses only multiplies and adds, so
Kambr can check every vector operation.

<!-- kambr-check: verify x86-avx2 -->
```kambr
scratch bounded_sine(values: f32s) -> f32s:
  let square = values * values
  let fifth = <0.0000027557319223985893> * square - <0.0001984126984126984>
  let fourth = fifth * square + <0.008333333333333333>
  let third = fourth * square - <0.16666666666666666>
  let second = third * square + <1.0>
  values * second
```

### Measured execution

These bars go back to the square root example. All four of these versions run on the same million-element input. The GCC automatic vectoriser can cope with this loop, so the two vectorised versions and Kambr finish about the same time.

<figure class="diagram diagram-benchmark">
<div class="diagram-panels">
<div class="diagram-panel">
<h4>All four versions</h4>
<svg viewBox="0 0 320 260" role="img" aria-labelledby="benchmark-all-title benchmark-all-desc">
<title id="benchmark-all-title">Square roots over a million floats</title>
<desc id="benchmark-all-desc">Median time in milliseconds: scalar C 4.003, autovectorized C 0.147, C intrinsics 0.146 and Kambr 0.147. All bars start at zero on the same scale.</desc>
<text class="diagram-label" x="112" y="22">Time (ms), smaller is faster</text>
<text class="diagram-label" x="8" y="65">Scalar C</text>
<rect class="diagram-operation" x="112" y="42" width="180.12" height="24" rx="3"/>
<text class="diagram-label" x="112" y="85">4.003 ms</text>
<text class="diagram-label" x="8" y="115">C auto</text>
<rect class="diagram-operation" x="112" y="92" width="6.60" height="24" rx="3"/>
<text class="diagram-label" x="128" y="111">0.147 ms</text>
<text class="diagram-label" x="8" y="165">C intrinsics</text>
<rect class="diagram-operation" x="112" y="142" width="6.59" height="24" rx="3"/>
<text class="diagram-label" x="128" y="161">0.146 ms</text>
<text class="diagram-label" x="8" y="215">Kambr</text>
<rect class="diagram-operation" x="112" y="192" width="6.61" height="24" rx="3"/>
<text class="diagram-label" x="128" y="211">0.147 ms</text>
<path class="diagram-flow" d="M112 226 H292"/>
<text class="diagram-label" x="112" y="248">0</text>
<text class="diagram-label" x="270" y="248">4 ms</text>
</svg>
</div>
<div class="diagram-panel">
<h4>Vector versions, enlarged</h4>
<svg viewBox="0 0 320 260" role="img" aria-labelledby="benchmark-vector-title benchmark-vector-desc">
<title id="benchmark-vector-title">Enlarged view of the three vector timings</title>
<desc id="benchmark-vector-desc">On a separate zero-to-0.16 millisecond scale, autovectorized C takes 0.147 milliseconds, C intrinsics 0.146 and Kambr 0.147.</desc>
<text class="diagram-label" x="112" y="22">Time (ms), smaller is faster</text>
<text class="diagram-label" x="8" y="90">C auto</text>
<rect class="diagram-operation" x="112" y="65" width="164.95" height="24" rx="3"/>
<text class="diagram-label" x="112" y="110">0.147 ms</text>
<text class="diagram-label" x="8" y="145">C intrinsics</text>
<rect class="diagram-operation" x="112" y="120" width="164.76" height="24" rx="3"/>
<text class="diagram-label" x="112" y="165">0.146 ms</text>
<text class="diagram-label" x="8" y="200">Kambr</text>
<rect class="diagram-operation" x="112" y="175" width="165.30" height="24" rx="3"/>
<text class="diagram-label" x="112" y="220">0.147 ms</text>
<path class="diagram-flow" d="M112 226 H292"/>
<text class="diagram-label" x="112" y="248">0</text>
<text class="diagram-label" x="248" y="248">0.16 ms</text>
</svg>
</div>
</div>
<figcaption>Ryzen 7 5800X3D, AVX2, GCC 14.3, 5 October 2026, while other work kept its 16 threads busy. Medians of 31 samples, each averaging four passes, with execution order rotated. The scalar row disables C's vectoriser.</figcaption>
</figure>

[Source code, flags and raw samples of the benchmark](https://github.com/overyonder/kambr/tree/main/demo/safe-root) contain bitwise result checks, guard-page tail checks and disassemblies.

## The programming model

Kambr has no branches inside a rack. Its execution model has three steps:
define the `tine`s, `comb` data `through` them, then `sweep` the results.

### One instruction, several numbers

<figure class="diagram">
<div class="diagram-panels">
<div class="diagram-panel">
<h4>Scalar: one number at a time</h4>
<svg viewBox="0 0 320 288" role="img" aria-labelledby="scalar-desk-title scalar-desk-description">
<title id="scalar-desk-title">One scalar add at a narrow desk</title>
<desc id="scalar-desk-description">The tape holds 4, 7, 2 and 9. Only 4 is on the narrow desk. One add instruction changes it to 5, leaving the other numbers unchanged. Advancing the tape brings the next number onto the desk.</desc>
<text class="diagram-label" x="18" y="25">Narrow desk</text>
<rect class="diagram-desk" x="18" y="40" width="66" height="208" rx="8"/>
<rect class="diagram-cell diagram-cell-active" x="24" y="54" width="54" height="44" rx="4"/>
<rect class="diagram-cell diagram-cell-idle" x="90" y="54" width="54" height="44" rx="4"/>
<rect class="diagram-cell diagram-cell-idle" x="156" y="54" width="54" height="44" rx="4"/>
<rect class="diagram-cell diagram-cell-idle" x="222" y="54" width="54" height="44" rx="4"/>
<text class="diagram-value" x="51" y="76">4</text>
<text class="diagram-value diagram-value-idle" x="117" y="76">7</text>
<text class="diagram-value diagram-value-idle" x="183" y="76">2</text>
<text class="diagram-value diagram-value-idle" x="249" y="76">9</text>
<path class="diagram-flow" d="M51 104 V128 M51 164 V182 M46 176 L51 182 L56 176"/>
<rect class="diagram-operation" x="26" y="130" width="50" height="32" rx="4"/>
<text class="diagram-value" x="51" y="146">+1</text>
<rect class="diagram-cell diagram-cell-active" x="24" y="190" width="54" height="44" rx="4"/>
<rect class="diagram-cell diagram-cell-idle" x="90" y="190" width="54" height="44" rx="4"/>
<rect class="diagram-cell diagram-cell-idle" x="156" y="190" width="54" height="44" rx="4"/>
<rect class="diagram-cell diagram-cell-idle" x="222" y="190" width="54" height="44" rx="4"/>
<text class="diagram-value" x="51" y="212">5</text>
<text class="diagram-value diagram-value-idle" x="117" y="212">7</text>
<text class="diagram-value diagram-value-idle" x="183" y="212">2</text>
<text class="diagram-value diagram-value-idle" x="249" y="212">9</text>
<text class="diagram-label" x="18" y="277">Advance the tape, then add again.</text>
</svg>
</div>
<div class="diagram-panel">
<h4>Vector: four numbers together</h4>
<svg viewBox="0 0 320 288" role="img" aria-labelledby="vector-desk-title vector-desk-description">
<title id="vector-desk-title">One vector add at a wide desk</title>
<desc id="vector-desk-description">All four numbers, 4, 7, 2 and 9, fit on the wide desk. One vector add instruction applies plus 1 to all four lanes, producing 5, 8, 3 and 10.</desc>
<text class="diagram-label" x="18" y="25">Wide desk</text>
<rect class="diagram-desk" x="18" y="40" width="288" height="208" rx="8"/>
<rect class="diagram-cell diagram-cell-active" x="24" y="54" width="54" height="44" rx="4"/>
<rect class="diagram-cell diagram-cell-active" x="90" y="54" width="54" height="44" rx="4"/>
<rect class="diagram-cell diagram-cell-active" x="156" y="54" width="54" height="44" rx="4"/>
<rect class="diagram-cell diagram-cell-active" x="222" y="54" width="54" height="44" rx="4"/>
<text class="diagram-value" x="51" y="76">4</text>
<text class="diagram-value" x="117" y="76">7</text>
<text class="diagram-value" x="183" y="76">2</text>
<text class="diagram-value" x="249" y="76">9</text>
<path class="diagram-flow" d="M51 104 V128 M117 104 V128 M183 104 V128 M249 104 V128"/>
<rect class="diagram-operation" x="26" y="130" width="248" height="32" rx="4"/>
<text class="diagram-instruction" x="150" y="146">one +1 instruction</text>
<path class="diagram-flow" d="M51 164 V182 M46 176 L51 182 L56 176 M117 164 V182 M112 176 L117 182 L122 176 M183 164 V182 M178 176 L183 182 L188 176 M249 164 V182 M244 176 L249 182 L254 176"/>
<rect class="diagram-cell diagram-cell-active" x="24" y="190" width="54" height="44" rx="4"/>
<rect class="diagram-cell diagram-cell-active" x="90" y="190" width="54" height="44" rx="4"/>
<rect class="diagram-cell diagram-cell-active" x="156" y="190" width="54" height="44" rx="4"/>
<rect class="diagram-cell diagram-cell-active" x="222" y="190" width="54" height="44" rx="4"/>
<text class="diagram-value" x="51" y="212">5</text>
<text class="diagram-value" x="117" y="212">8</text>
<text class="diagram-value" x="183" y="212">3</text>
<text class="diagram-value" x="249" y="212">10</text>
<text class="diagram-label" x="18" y="277">The same add changes every lane.</text>
</svg>
</div>
</div>
<figcaption>Highlighted cells are processed by one add instruction. Four vector lanes are shown here.</figcaption>
</figure>

Picture a person at a desk with a long tape passing over it. In a scalar
loop, they add 1 to the number in front of them, then advance the tape and
repeat. A vector operation gives them a wider desk with several numbers side
by side, and linked pens apply the one instruction to all of them at once.
This is SIMD, *single instruction, multiple data*, and each position is a
*lane*. A processor holds the values in a vector register, and its width sets
how many fit: a 128-bit register holds four 32-bit numbers, and a 256-bit
register holds eight. Kambr
calls the row of values held together a *rack*.

### Tines

This comb takes the square root of each nonnegative number, and for a
negative number it takes the root of the magnitude and keeps the sign, so 16
becomes 4 and −4 becomes −2:

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
tine #nonnegative(values: f32s) means values >= <0.0>
tine #negative(values: f32s) means values < <0.0>

comb signed_root(values: f32s) -> f32s:
  through #nonnegative(values) into positive_roots:
    sqrt(values)

  through #negative(values) into negative_roots:
    -sqrt(-values)

  sweep:
    | #nonnegative(values) => positive_roots
    | #negative(values) => negative_roots
    | (#nonnegative(values) or #negative(values)) gaps => <0.0>
```

A `tine`, named after the prongs of a comb, is a labelled *mask*: a
true-or-false choice for each lane. Read the first line as “the nonnegative
tine catches numbers that are greater than or equal to zero”. `<0.0>` is a
*uniform*, one scalar value shared by every lane, and the angle brackets mark
every point where a scalar becomes a rack, so the cost of broadcasting is
always visible:

```text
values:        [16,    -4,     9,    -1]
#nonnegative: [true, false,  true, false]
#negative:    [false, true, false,  true]
```

Tines are defined outside the comb, so another comb can reuse them with
different data. They store no global mask: applying `#nonnegative(values)`
computes the mask for that particular input.

### Combs and through blocks

The `comb` keyword tells the compiler that `signed_root` chooses work for
individual lanes. Its through blocks supply that work, and its sweep chooses
the result. Read `through #nonnegative(values) into positive_roots:` as
“calculate the nonnegative lanes using the body below, and bind those results
to `positive_roots`”:

```text
values:         [16, -4, 9, -1]
positive_roots: [ 4,  ·, 3,  ·]
negative_roots: [ ·, -2, ·, -1]
```

The dots mark undefined lanes. At each use of `positive_roots`, Kambr
checks that the mask selects only defined lanes. The roots can stay
in a vector register.

### Sweeps

A sweep operation selects the values which escape the function, in order, trying all its arms. The first two arms get the root for each lane from the through block where it was computed. The last arm assigns zero to lanes which were in neither mask, determined by gaps; this is a perfect complement of the two masks, so that a NaN which failed both comparisons can still get a value. The result is `[4, -2, 3, -1]` with the same values in the same lanes. Since `sweep:` is the result form of the comb, it doesn't require the return keyword.

Trying to read `positive_roots` in a negative lane would be an error at compile time. If you want a full intermediate rack for some subsequent computation, a through fallback like `else <0.0>` will define all the lanes. An optional _ final arm collects the unmatched lanes, which is omitted when the masks are guaranteed to cover all the lanes (as is the case here for tines and their gaps). Undefined lanes cannot trap or raise an FPE; in hardware CPU profiles they get benign operands, and WebAssembly SIMD has no FPE flags.

[Lesson 8](/docs/playground/#lesson-8) will let you experiment with reading an undefined lane, and inserting a fallback to examine the results. [Tines, through and sweeps](/docs/tines-and-through/) define scope and masking.

## Characteristics

### Fused stages

*Fusion* is the general compiler term for combining pieces of work so they
execute together. In `| name <| expression`, the expression flows from right
to left into its name. It's still a binding, but the leading `|` marks it as a
fused stage, and the compiler keeps consecutive stages together as one
contiguous sequence of vector instructions. Here a `scratch`, a function of
racks that doesn't need tines, calculates a new position in two stages:

```kambr
scratch advance(positions: f32s, velocities: f32s, <dt: f32>) -> f32s:
  | step  <| velocities * <dt>
  | moved <| positions + step
  moved
```

The names keep the calculation legible, while on AVX2 the code becomes one
`vbroadcastss` to share `dt` across the lanes and one `vfmadd231ps`, a fused
multiply-add that rounds the combined calculation once. Strict WebAssembly
SIMD has no such instruction, so that target keeps the multiply and add
separate. [Fused bindings](/docs/fused-bindings/) defines which rewrites Kambr
permits.

### Packs, racks and stacks

A `pack` describes one record, here a particle with a position, velocity and
age:

```kambr
pack Particles {
  f32: position, velocity;
  u8: age;
}
```

A `stack` stores many packs as columns, so 600 particles become 600 positions
together, 600 velocities together and 600 ages together, and each column
splits into racks at the target's SIMD width. Remember the hierarchy as
"define our pack, then rack 'em and stack 'em".

<figure class="diagram diagram-data-layout">
<div class="diagram-scroll" tabindex="0" role="region" aria-label="Particle storage diagram, scroll horizontally on a narrow screen">
<svg viewBox="0 0 680 250" role="img" aria-labelledby="data-layout-title data-layout-description">
<title id="data-layout-title">One pack and a stack of columnar records</title>
<desc id="data-layout-description">A particle pack has a position, velocity and age. A stack of 600 particles has a column of 600 positions, a column of 600 velocities and a column of 600 ages. A rack selects a SIMD-width slice of a column. The first eight positions form one AVX2 float rack.</desc>
<text class="diagram-label" x="18" y="23">pack: one particle</text>
<rect class="diagram-cell" x="18" y="37" width="202" height="39" rx="4"/>
<rect class="diagram-cell" x="236" y="37" width="202" height="39" rx="4"/>
<rect class="diagram-cell" x="454" y="37" width="202" height="39" rx="4"/>
<text class="diagram-value" x="119" y="57">position: f32</text>
<text class="diagram-value" x="337" y="57">velocity: f32</text>
<text class="diagram-value" x="555" y="57">age: u8</text>
<text class="diagram-label" x="18" y="111">stack: 600 particles, one column per field</text>
<text class="diagram-label" x="18" y="151">positions</text>
<rect class="diagram-cell diagram-cell-active" x="135" y="130" width="138" height="33" rx="4"/>
<rect class="diagram-cell" x="281" y="130" width="375" height="33" rx="4"/>
<text class="diagram-value" x="204" y="147">p₀ … p₇</text>
<text class="diagram-value" x="468" y="147">p₈ … p₅₉₉</text>
<text class="diagram-label" x="18" y="195">velocities</text>
<rect class="diagram-cell" x="135" y="174" width="521" height="33" rx="4"/>
<text class="diagram-value" x="395" y="191">v₀ … v₅₉₉</text>
<text class="diagram-label" x="18" y="239">ages</text>
<rect class="diagram-cell" x="135" y="218" width="521" height="27" rx="4"/>
<text class="diagram-value" x="395" y="232">a₀ … a₅₉₉</text>
</svg>
</div>
<figcaption>The highlighted slice is one eight-lane AVX2 rack in a stack's column layout. The caller supplies a separate column for each field.</figcaption>
</figure>

A `run` applies scratches and combs to whole stacks. This one feeds a column
of positions into `signed_root` and returns the stack with the results:

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 with 4 -->
```kambr
pack Positions {
  f32: value;
}

run roots(positions: stack Positions) -> stack Positions:
  positions with { value: signed_root(positions.value) }
```

The stack carries its count, which needn't be a multiple of the rack width,
and the final rack loads and stores only the records that exist. Calling the
run moves the stack into it, so the run updates the column in place. A run can
also choose which records to touch: `where #young` after its result would
update only the young particles, while `compact` keeps only them, moved to the
front of each column, and shrinks the count to match:

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
pack Particles {
  f32: position, velocity;
  u8: age;
}

run young_only(particles: stack Particles) -> stack Particles:
  let age = widen(particles.age)
  tine #young means age < <2>
  compact particles where #young
```

Which is faster depends on how many particles survive, so the source chooses.

### Slow code

Use `slow` for setup, bookkeeping, state and calls to C. A [slow block](/docs/slow-tier/#slow-blocks)
inside a run can return a scalar. In this WebAssembly example the block
sums the integers from zero up to `steps`, excluding `steps` itself.

```kambr
run shift(values: []i32, out: mut []i32, <steps: i32>):
  let rack = values[<0>]
  let <offset: i32> = slow {
    total: i32 := 0
    for index from 0 up to steps:
      total <- total + index
    total
  }
  out[<0>] <- rack + <offset>
```

The angle brackets in `rack + <offset>` broadcast the sum to every lane.
That addition needs the result of the scalar loop. When two calculations
are independent, Kambr can [interleave their instructions on x86](/docs/playground/#lesson-13).

### Verified output

`kambrc --verify-native` disassembles the object and checks the vector
code against the selected profile. In a native register kernel, each
rack fits in one physical register. Calls and spills fail verification.
For a native run, Kambr also checks the loop, memory accesses and
register saves. WebAssembly has its own [instruction checks](/docs/slow-tier/#verification).

## Notation

Most of Kambr reads like any expression language. These marks are its own:

| Mark | Example | Meaning |
| --- | --- | --- |
| `<...>` | `<dt>`, `<0.5>` | a uniform: one value shared by every lane |
| `#name` | `#valid` | a tine: a named mask of lanes |
| `\| name <\| e` | `\| moved <\| positions + step` | a fused stage: `e` flows into `name` |
| `\| #tine => e` | `\| #valid => rooted` | a sweep arm: the lanes of `#tine` take `e` |
| `:=` and `<-` | `total := <0.0>`, `total <- total + x` | a mutable location, and assigning to it |
| `~~` | `~~ a comment` | a comment to the end of the line |

`~~` evokes furrows in combed sand. Kambr borrows `let` bindings,
expression-based conditionals and `(* ... *)` block comments from OCaml, and
indentation from Python, with a line ending in `:` opening a body.
[The tutorial](/docs/playground/#reading-kambr) explains each mark for readers
who come from C or Python.

## Targets

| Profile | Rack | Compiles |
| --- | --- | --- |
| `x86-sse2` | one 128-bit register, 4 32-bit lanes | float racks and a 32-bit integer subset, as assembly |
| `x86-avx2` | one 256-bit register, 8 32-bit lanes | float racks and a 32-bit integer subset, as assembly |
| `x86-avx512` | one 512-bit register, 16 32-bit lanes | float racks and a 32-bit integer subset, as assembly |
| `aarch64-neon` | one 128-bit register, 4 32-bit lanes | float racks and a 32-bit integer subset, as assembly |
| `wasm-simd128` | one `v128`, 4 `f32` lanes | float and integer racks, runs and whole programs, as C |

Native profiles also compile stack runs over `f32`, `i32` and `u32`
columns. All three x86 profiles support [counted loops over 32-bit
integer views](/docs/packs-and-runs/#x86-view-runs). SSE2 and AVX2 also
support 16-bit integer views. On SSE2 you can enable [four-word
operations](/docs/primitives-operations-and-targets/#four-word-operations)
for CPUs with the corresponding extensions.

[Primitives, operations, and targets](/docs/primitives-operations-and-targets/) lists what each profile
compiles, [the backend](/docs/backend/#whole-programs) explains which parts
of a program come from Kambr and which use a platform C compiler, and
[the roadmap](/docs/roadmap/) covers what comes next.

`kambrc --emit-c` writes C for your own toolchain, embedding the kernel
assembly on native targets and using SIMD intrinsics on WebAssembly. Kambr can
call C functions and exchange records, unions and typed callbacks across the C
ABI, as [the compiler command](/docs/kambrc/#c-output-and-c-interoperation)
explains.

## GPU execution: the design

On an NVIDIA GPU, the new rack is sized for a warp of 32 threads, each containing a value for one lane, and Kambr will ensure no sneaky loop runs the rack sequentially within a thread.

<figure class="diagram diagram-gpu-rack">
<div class="diagram-scroll" tabindex="0" role="region" aria-label="GPU rack diagram, scroll horizontally on a narrow screen">
<svg viewBox="0 0 680 228" role="img" aria-labelledby="home-gpu-title home-gpu-description">
<title id="home-gpu-title">A proposed GPU rack maps values across a warp</title>
<desc id="home-gpu-description">32 values map to 32 thread lanes. Lanes zero, one, two, thirty and thirty-one are illustrated, with the intervening lanes omitted. Each participating thread applies plus one to its own value, and Kambr checks that mapping while hardware schedules the warp.</desc>
<text class="diagram-label" x="18" y="24">Column in memory: 32 values</text>
<rect class="diagram-cell diagram-cell-active" x="18" y="38" width="644" height="32" rx="4"/>
<text class="diagram-value" x="340" y="54">One value per thread lane</text>
<path class="diagram-flow" d="M68 76 V100 M176 76 V100 M284 76 V100 M392 76 V100 M500 76 V100 M610 76 V100"/>
<rect class="diagram-cell diagram-cell-active" x="18" y="106" width="100" height="38" rx="4"/>
<rect class="diagram-cell diagram-cell-active" x="126" y="106" width="100" height="38" rx="4"/>
<rect class="diagram-cell diagram-cell-active" x="234" y="106" width="100" height="38" rx="4"/>
<rect class="diagram-cell diagram-cell-active" x="342" y="106" width="100" height="38" rx="4"/>
<rect class="diagram-cell diagram-cell-active" x="450" y="106" width="100" height="38" rx="4"/>
<rect class="diagram-cell diagram-cell-active" x="558" y="106" width="104" height="38" rx="4"/>
<text class="diagram-value" x="68" y="125">0: +1</text>
<text class="diagram-value" x="176" y="125">1: +1</text>
<text class="diagram-value" x="284" y="125">2: +1</text>
<text class="diagram-value" x="392" y="125">…</text>
<text class="diagram-value" x="500" y="125">30: +1</text>
<text class="diagram-value" x="610" y="125">31: +1</text>
<text class="diagram-label" x="18" y="181">Kambr checks lane mapping and permitted costs.</text>
<text class="diagram-label" x="18" y="213">Hardware schedules the warp.</text>
</svg>
</div>
<figcaption>GPU design: each thread performs one lane's arithmetic in parallel with the other threads of its warp.</figcaption>
</figure>

The first suggested profile, `nvidia-ptx-sm120a`, will generate inspectable PTX and pre-compile a cubin with a fixed NVIDIA toolchain. Kambr will ensure the device object is loaded, exactly these bytes, not some other PTX JIT-compiled if you're feeling lucky.

The vectorization restriction applies to the GPU's tensor cores, which perform nothing but multiply entire tiles of two matrices. You get tensor-core code for a matrix product, or the compilation fails; `slow { ... }` means a fall-back to the regular CUDA cores. You get the declared number format (from 4-bit NVFP4 up to TF32), or no such instruction is present in the profile and the compilation fails (no silent widening). A fused sequence compiles to a single kernel, whose intermediates all stay on chip; there's no point paying the price of a device-memory round-trip for each norm/activation/softmax.

Some of these can be verified in the artifact, and some only at runtime:

| Checkable contract | Needs execution evidence |
| --- | --- |
| lane mapping and permitted control flow | input-dependent inactive lanes and workload balance |
| matrix products on tensor-core instructions, in their declared formats | how fully the tensor cores are kept busy |
| one kernel per fused region, its intermediate values kept on chip | memory bandwidth achieved between regions |
| no forbidden spills in strict regions | achieved occupancy and the best register policy |
| explicit lane-to-address patterns | memory transactions, caches and transfer costs |
| declared numerical and synchronisation rules | elapsed time and application throughput |

[The GPU design](/docs/gpu/) defines the suggested contract, extending to later SPIR-V/Vulkan and direct physical backends, and [the comparison with ISPC and Bend 2](/docs/comparisons/#gpu-execution-kambr-ispc-and-bend) makes the distinction between lane-parallel kernels and parallel fork–join tasks.

## Projects using Kambr

We built Kambr while optimising [Archivist](https://archivist.over-yonder.tech/), our game launcher. [Skjár](https://skjar.dev/) draws the collection. [Hashr](https://archivist.over-yonder.tech/hashing) identifies files. Its four checksums gave us a way to measure how well Kambr schedules scalar and vector work together.

<div class="project">
<img src="/images/the-loong-game.svg" alt="" width="1440" height="960" loading="lazy">
<div>
<h3>The Loong Game</h3>
<p>An open source bot and toolkit for the 2026 UNSW Battlecode tournament. The Loong Game uses Kambr to compile room-counting kernels to WebAssembly through C, at 437 points a turn against 435 for hand-written intrinsics.</p>
<ul>
<li><a href="https://over-yonder.tech/games/loong/the-choice/#kambr-for-vector-kernels">The choice: Kambr for vector kernels</a></li>
<li><a href="https://over-yonder.tech/games/loong/counting-room-faster/#keeping-it-vectorised">Counting room faster: keeping it vectorised</a></li>
</ul>
</div>
</div>

## Getting Kambr

The compiler, `kambrc`, is written in OCaml, and
[its repository](https://github.com/overyonder/kambr) explains how to build it
in a pinned Nix development shell. [The kambrc command](/docs/kambrc/) lists its
modes and options. Kambr is released under the MIT-SLOP licence, and it's pre-1.0,
so the language and its binary boundaries may still change between versions.

### Syntax highlighting

These Tree-sitter grammar packages provide parsing and highlighting for editor
integrations. They don't include the compiler:

<ul class="link-row">
<li><a class="link-button" href="https://pypi.org/project/tree-sitter-kambr/">PyPI · tree-sitter-kambr</a></li>
<li><a class="link-button" href="https://www.npmjs.com/package/tree-sitter-kambr">npm · tree-sitter-kambr</a></li>
<li><a class="link-button" href="https://crates.io/crates/tree-sitter-kambr">Cargo · tree-sitter-kambr</a></li>
</ul>

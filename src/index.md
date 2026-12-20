<h1><span class="wordmark">Kambr</span><img src="{{asset:images/logo.svg}}" alt="" width="561" height="108"></h1>
<img class="fjord" src="{{asset:images/aurora.png}}" alt="" width="1700" height="840" fetchpriority="high">
<p class="home-intro"><strong>Kambr is a language and compiler that does for speed what Rust does for safety.</strong> It guarantees that vector operations compile to SIMD instructions or the build fails. You mark scalar code with <code>slow</code>.</p>

## No silent scalar fallbacks

A routine edit can stop a compiler from vectorising a loop. The build still passes, so you may only notice when you benchmark the program or read the assembly.

Kambr catches that change at compile time. If the target can’t perform a vector operation with SIMD instructions, Kambr rejects it.

In our [strict floating-point test](https://github.com/overyonder/kambr/blob/main/demo/soa-proof/c/COMPILER_NOTES.md#unsupported-vector-operation), GCC and Clang both accepted this loop and called `sinf` once per element.

```c
void sin_array_scalar(const float *input, float *output, size_t count)
{
    for (size_t i = 0; i < count; ++i)
        output[i] = sinf(input[i]);
}
```

Kambr rejects the vector call to `sin` because its AVX2 profile has no SIMD implementation for it.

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

[Reproduce the compiler error](/docs/playground/#lesson-11)

`kambrc --verify-native` also disassembles the compiled object. If a native register kernel spills a register or calls a function, verification fails. [See what Kambr checks on each target](/docs/primitives-operations-and-targets/).

<section class="home-proof" aria-labelledby="scalar-and-vector-instructions-in-one-loop">
<div>
<h2 id="scalar-and-vector-instructions-in-one-loop">Four checksums in one pass</h2>
<p>We wrote <a href="https://github.com/overyonder/haeshr">Hæshr</a>’s four-checksum loop in Kambr. On supported x86-64 CPUs it calculates CRC32, MD5, SHA-1 and SHA-256 in one pass as <a href="https://archivist.over-yonder.tech/">Archivist</a> reads a file.</p>
<p>While one MD5 step waits for the previous result, the processor can advance the other checksums. Interleaving the instructions cut CPU time by 22% compared with source order and 16% compared with Hæshr’s earlier Odin build.</p>
<p><a href="/docs/playground/#lesson-13">Try both schedules</a> · <a href="/docs/comparisons/#four-checksums-in-one-pass">See the benchmark</a></p>
</div>
<figure class="checksum-chart">
<figcaption>CPU time for 64 MiB <span>Lower is better</span></figcaption>
<div><span>Kambr (source order)</span><b>97.1 ms</b><svg viewBox="0 0 1000 7" preserveAspectRatio="none" aria-hidden="true"><rect width="971" height="7"/></svg></div>
<div><span>Hæshr (earlier Odin build)</span><b>90.5 ms</b><svg viewBox="0 0 1000 7" preserveAspectRatio="none" aria-hidden="true"><rect width="905" height="7"/></svg></div>
<div><span>Hand-scheduled assembly</span><b>78.9 ms</b><svg viewBox="0 0 1000 7" preserveAspectRatio="none" aria-hidden="true"><rect width="789" height="7"/></svg></div>
<div><span>Kambr (interleaved)</span><b>76.0 ms</b><svg viewBox="0 0 1000 7" preserveAspectRatio="none" aria-hidden="true"><rect width="760" height="7"/></svg></div>
<p>Ryzen 7 5800X3D · one thread · median of 21 runs</p>
</figure>
</section>

## Portable SIMD

Write a loop once and let Kambr choose the register width for each target. Kambr handles the remaining elements when the array doesn’t fill a register.

You can also choose which elements take part in a calculation. Here `#valid` selects the nonnegative inputs for `sqrt`. The other lanes return zero. Click an input to change it.

<figure class="root-demo">
<figcaption><strong>safe_root</strong> <span>AVX2 · 8 × f32</span></figcaption>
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
<div class="lane-controls" hidden><span><output id="lane-mask" aria-label="Active lanes"></output></span><button type="button">Reset</button></div>
</figure>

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

[Try a mask in the playground](/docs/playground/#lesson-8) · [Work with arrays](/docs/packs-and-runs/)

## Targets and C integration

Kambr supports SSE2, AVX2 and AVX-512 on x86, NEON on Arm64 and SIMD128 on WebAssembly. [Check which operations each target supports](/docs/primitives-operations-and-targets/).

Use `kambrc --emit-c` to build with your own C toolchain. Kambr embeds assembly for native kernels and emits SIMD intrinsics for WebAssembly. You can [call C functions and exchange records, unions and callbacks](/docs/kambrc/#c-output-and-c-interoperation).

## Getting Kambr

Run `opam install .` in the [compiler checkout](https://github.com/overyonder/kambr#using-the-compiler) or use its Nix development shell. To check native code, install the [assembler and disassembler for your target](/docs/kambrc/#tools-and-environment).

[Open the playground](/docs/playground/) · [Read the syntax reference](/docs/syntax/) · [Compiler options](/docs/kambrc/)

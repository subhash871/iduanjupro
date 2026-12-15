// GLSL adaptation of FidelityFX Super Resolution 1.0, ffx_fsr1.h
// https://github.com/GPUOpen-Effects/FidelityFX-FSR
// Copyright (c) 2021 Advanced Micro Devices, Inc. All rights reserved.
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in
// all copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

//!HOOK MAIN
//!BIND HOOKED
//!WIDTH OUTPUT.w
//!HEIGHT OUTPUT.h
//!WHEN OUTPUT.w HOOKED.w > OUTPUT.h HOOKED.h > +
//!DESC FSR 1.0 | EASU

// Layout around the output sample, in source texels:
//    b c
//  e f g h
//  i j k l
//    n o
const vec2 taps[12] = vec2[12](
    vec2(0,-1), vec2(1,-1),
    vec2(-1,0), vec2(0,0), vec2(1,0), vec2(2,0),
    vec2(-1,1), vec2(0,1), vec2(1,1), vec2(2,1),
    vec2(0,2), vec2(1,2)
);

vec3 easuEdge(float up, float left, float center, float right, float down) {
    vec2 a = vec2(left, up), b = vec2(right, down);
    vec2 slope = b - a;
    vec2 peak = max(abs(b - center), abs(center - a));
    vec2 coherence = min(abs(slope) / max(peak, vec2(1e-6)), vec2(1.0));
    return vec3(slope, dot(coherence, coherence));
}

vec4 hook() {
    vec2 pixel = HOOKED_pos * HOOKED_size - 0.5;
    vec2 f = fract(pixel);
    vec2 origin = floor(pixel) + 0.5;
    vec4 c[12];
    float y[12];
    for (int i = 0; i < 12; ++i) {
        c[i] = HOOKED_tex((origin + taps[i]) * HOOKED_pt);
        y[i] = dot(c[i].rgb, vec3(0.5, 1.0, 0.5));
    }
    vec3 top = mix(easuEdge(y[0], y[2], y[3], y[4], y[7]),
                   easuEdge(y[1], y[3], y[4], y[5], y[8]), f.x);
    vec3 bottom = mix(easuEdge(y[3], y[6], y[7], y[8], y[10]),
                      easuEdge(y[4], y[7], y[8], y[9], y[11]), f.x);
    vec3 edge = mix(top, bottom, f.y);
    vec2 dir = dot(edge.xy, edge.xy) < 1.0 / 32768.0 ? vec2(1, 0) : normalize(edge.xy);
    float strength = edge.z * edge.z * 0.25;
    float stretch = 1.0 / max(abs(dir.x), abs(dir.y));
    vec2 axis = mix(vec2(1.0), vec2(stretch, 0.5), strength);
    float lobe = mix(0.5, 0.21, strength);
    vec4 total = vec4(0.0);
    float weights = 0.0;
    for (int i = 0; i < 12; ++i) {
        vec2 delta = taps[i] - f;
        vec2 v = axis * vec2(dot(delta, dir), dot(delta, vec2(-dir.y, dir.x)));
        float r2 = min(dot(v, v), 1.0 / lobe);
        // Polynomial approximation to windowed Lanczos-2, with a movable first zero.
        float window = 1.0 - lobe * r2;
        float sinc = 1.0 - 0.4 * r2;
        float w = window * window * (1.5625 * sinc * sinc - 0.5625);
        total += c[i] * w;
        weights += w;
    }
    vec4 lo = min(min(c[3], c[4]), min(c[7], c[8]));
    vec4 hi = max(max(c[3], c[4]), max(c[7], c[8]));
    return clamp(total / max(weights, 1e-6), lo, hi);
}

//!HOOK MAIN
//!BIND HOOKED
//!DESC FSR 1.0 | RCAS with noise attenuation

#define SR_SHARPEN 0.450000

float rcasY(vec3 color) {
    return dot(color, vec3(0.5, 1.0, 0.5));
}

vec4 hook() {
    vec4 center = HOOKED_tex(HOOKED_pos);
    vec3 a = HOOKED_texOff(vec2(0,-1)).rgb;
    vec3 b = HOOKED_texOff(vec2(-1,0)).rgb;
    vec3 c = HOOKED_texOff(vec2(1,0)).rgb;
    vec3 d = HOOKED_texOff(vec2(0,1)).rgb;
    vec3 sum = a + b + c + d;
    vec3 lo = min(min(a, b), min(c, d));
    vec3 hi = max(max(a, b), max(c, d));
    vec3 dark = min(lo, center.rgb) / max(4.0 * hi, vec3(1e-6));
    vec3 light = (1.0 - max(hi, center.rgb)) / max(4.0 * (1.0 - lo), vec3(1e-6));
    vec3 limit = min(dark, light);
    float gain = clamp(min(limit.r, min(limit.g, limit.b)), 0.0, 0.1875);
    float y = rcasY(center.rgb);
    float high = max(y, max(max(rcasY(a), rcasY(b)), max(rcasY(c), rcasY(d))));
    float low = min(y, min(min(rcasY(a), rcasY(b)), min(rcasY(c), rcasY(d))));
    float noise = abs(rcasY(sum) * 0.25 - y) / max(high - low, 1e-6);
    gain *= SR_SHARPEN * (1.0 - 0.5 * min(noise, 1.0));
    return vec4((center.rgb - gain * sum) / (1.0 - 4.0 * gain), center.a);
}

//!HOOK MAIN
//!BIND HOOKED
//!DESC STV | DCT block edges and gradient debanding

#define SR_DEBLOCK 1
#define SR_DEBAND 1

float magnitude(vec3 v) {
    v = abs(v);
    return max(v.r, max(v.g, v.b));
}

// Reject true edges and texture. A compression step is larger than either
// adjacent slope and confined to the two pixels straddling an 8x8 boundary.
vec3 blockCorrection(vec3 center, vec2 axis) {
    vec3 across = HOOKED_texOff(axis).rgb;
    vec3 before = HOOKED_texOff(-axis).rgb;
    vec3 after = HOOKED_texOff(2.0 * axis).rgb;
    vec3 delta = across - center;
    float peak = magnitude(delta);
    float slope = max(magnitude(before - center), magnitude(after - across));
    float confidence = smoothstep(0.001, 0.012, peak - 1.5 * slope);
    return delta * (0.31 * confidence * (1.0 - smoothstep(0.035, 0.085, peak)));
}

vec3 random3(vec2 pixel) {
    vec3 h = fract(pixel.xyx * vec3(0.1031, 0.1030, 0.0973));
    h += dot(h, h.yzx + 33.33);
    return fract((h.xxy + h.yzz) * h.zyx);
}

vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    vec2 pixel = floor(HOOKED_pos * HOOKED_size);
    vec3 result = c.rgb;
#if SR_DEBLOCK
    vec2 block = mod(pixel, 8.0);
    if (block.x == 0.0 || block.x == 7.0)
        result += blockCorrection(c.rgb, vec2(block.x == 0.0 ? -1.0 : 1.0, 0.0));
    if (block.y == 0.0 || block.y == 7.0)
        result += blockCorrection(c.rgb, vec2(0.0, block.y == 0.0 ? -1.0 : 1.0));
#endif
#if SR_DEBAND
    vec3 seed = random3(pixel);
    vec2 offset = vec2(1.5 + 3.5 * seed.x, 4.0 * seed.y - 2.0);
    vec2 perpendicular = vec2(-offset.y, offset.x);
    vec3 a = HOOKED_texOff(offset).rgb;
    vec3 b = HOOKED_texOff(-offset).rgb;
    vec3 d = HOOKED_texOff(perpendicular).rgb;
    vec3 e = HOOKED_texOff(-perpendicular).rgb;
    vec3 average = 0.25 * (a + b + d + e);
    float variation = max(max(magnitude(a - c.rgb), magnitude(b - c.rgb)),
                          max(magnitude(d - c.rgb), magnitude(e - c.rgb)));
    float flatness = (1.0 - smoothstep(0.010, 0.028, variation))
                   * (1.0 - smoothstep(0.003, 0.009, magnitude(average - c.rgb)));
    float triangular = seed.z - random3(pixel + vec2(71.0, 107.0)).z;
    result += flatness * (0.67 * (average - result) + triangular / 255.0);
#endif
    return vec4(result, c.a);
}

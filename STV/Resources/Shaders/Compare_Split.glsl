//!HOOK MAIN
//!BIND MAIN
//!BIND ORIG_FRAME
//!DESC STV | Original left, enhanced right

#define SPLIT_POS 0.500000

vec4 hook() {
    float x = floor(MAIN_pos.x * MAIN_size.x);
    float divider = floor(SPLIT_POS * MAIN_size.x + 0.5);
    if (x == divider || x == divider - 1.0)
        return vec4(0.87, 1.0, 0.98, 1.0);
    return x < divider ? ORIG_FRAME_tex(MAIN_pos) : MAIN_tex(MAIN_pos);
}

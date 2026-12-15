//!HOOK MAIN
//!BIND HOOKED
//!SAVE ORIG_FRAME
//!DESC STV | Capture unprocessed RGB

vec4 hook() {
    return HOOKED_tex(HOOKED_pos);
}

//!HOOK OUTPUT
//!DESC FSR RCAS (stub-fixed)
//!BIND HOOKED
//!WIDTH HOOKED.w
//!HEIGHT HOOKED.h

vec4 hook() {
    return HOOKED_tex(HOOKED_pos);
}

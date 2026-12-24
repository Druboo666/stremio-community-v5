// Motion interpolation for the bundled mpv, without Python.
//
// mpv's "vapoursynth" video filter talks to VapourSynth through the VSScript
// interface, which normally means embedding a Python interpreter to run a .vpy
// file. This library implements that interface itself and builds the filter
// chain directly, so only libvapoursynth and the interpolation plugins ship
// with the app. The chain follows Stremio-Kai's svp_*.vpy scripts:
//
//   mvtools  Super > Analyse (backward + forward) > FlowFPS or BlockFPS
//   svpflow  svp1.Super > svp1.Analyse > svp2.SmoothFps (open-svpflow; the original
//            plugins need the SVP Manager app and an older VapourSynth)
//
// Settings arrive in the filter's user-data as "key=value;key=value":
//   engine=mvtools|svpflow  num=, den= output rate  profile=film|anime
//   quality=fast|balanced|high  gpu=0|1  threads=  cache= (MB)
#define VAPOURSYNTH_API_MINOR 0
#include <VSScript4.h>
#include <VapourSynth4.h>
#include <dlfcn.h>
#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

struct VSScript {
    VSCore *core;
    VSMap *vars;
    VSNode *out;
    char error[1024];
    int failed;
};

static const VSAPI *vs;
static char libdir[1024];

static int fail(VSScript *s, const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(s->error, sizeof(s->error), fmt, ap);
    va_end(ap);
    s->failed = 1;
    return 1;
}

// ---- settings ----

static int option(VSScript *s, const char *key, char *dst, size_t size) {
    int err = 0;
    const char *p = vs->mapGetData(s->vars, "user_data", 0, &err);
    size_t klen = strlen(key);
    while (!err && p && *p) {
        const char *end = strchr(p, ';');
        size_t len = end ? (size_t)(end - p) : strlen(p);
        if (len > klen && !strncmp(p, key, klen) && p[klen] == '=') {
            size_t vlen = len - klen - 1;
            if (vlen >= size) return 0;
            memcpy(dst, p + klen + 1, vlen);
            dst[vlen] = 0;
            return 1;
        }
        p = end ? end + 1 : NULL;
    }
    return 0;
}

static int64_t option_int(VSScript *s, const char *key, int64_t def, int64_t lo, int64_t hi) {
    char v[32], *end;
    if (!option(s, key, v, sizeof(v))) return def;
    long long n = strtoll(v, &end, 10);
    if (end == v || *end) return def;
    return n < lo ? lo : n > hi ? hi : n;
}

static int option_is(VSScript *s, const char *key, const char *value) {
    char v[32];
    return option(s, key, v, sizeof(v)) && !strcmp(v, value);
}

// ---- calling VapourSynth functions ----

static VSMap *args_with(const char *key, VSNode *node) {
    VSMap *a = vs->createMap();
    if (node) vs->mapSetNode(a, key, node, maReplace);
    return a;
}

static void set_int(VSMap *m, const char *k, int64_t v) { vs->mapSetInt(m, k, v, maReplace); }

static void set_str(VSMap *m, const char *k, const char *v) {
    vs->mapSetData(m, k, v, -1, dtUtf8, maReplace);
}

// Runs a plugin function and frees its arguments. Returns NULL after recording an error.
static VSMap *call(VSScript *s, const char *ns, const char *func, VSMap *args) {
    VSPlugin *plugin = vs->getPluginByNamespace(ns, s->core);
    VSMap *res = plugin ? vs->invoke(plugin, func, args) : NULL;
    vs->freeMap(args);
    if (!res) {
        fail(s, "VapourSynth plugin '%s' is not loaded", ns);
        return NULL;
    }
    const char *err = vs->mapGetError(res);
    if (err) {
        fail(s, "%s.%s: %s", ns, func, err);
        vs->freeMap(res);
        return NULL;
    }
    return res;
}

static VSNode *call_node(VSScript *s, const char *ns, const char *func, VSMap *args) {
    VSMap *res = call(s, ns, func, args);
    if (!res) return NULL;
    int err = 0;
    VSNode *node = vs->mapGetNode(res, "clip", 0, &err);
    vs->freeMap(res);
    if (!node) fail(s, "%s.%s returned no clip", ns, func);
    return node;
}

static int load_plugin(VSScript *s, const char *ns, const char *path) {
    if (vs->getPluginByNamespace(ns, s->core)) return 0;
    VSMap *a = vs->createMap();
    set_str(a, "path", path);
    VSMap *res = call(s, "std", "LoadPlugin", a);
    if (!res) return 1;
    vs->freeMap(res);
    return 0;
}

static VSNode *assume_fps(VSScript *s, VSNode *clip, int64_t num, int64_t den) {
    VSMap *a = args_with("clip", clip);
    set_int(a, "fpsnum", num);
    set_int(a, "fpsden", den);
    return call_node(s, "std", "AssumeFPS", a);
}

// ---- engines ----

static VSNode *run_mvtools(VSScript *s, VSNode *clip, int64_t num, int64_t den) {
    const VSVideoInfo *vi = vs->getVideoInfo(clip);
    char path[1100];
    snprintf(path, sizeof(path), "%s/libmvtools.dylib", libdir);
    if (load_plugin(s, "mv", path)) return NULL;

    int fast = option_is(s, "quality", "fast"), high = option_is(s, "quality", "high");
    int anime = option_is(s, "profile", "anime");
    double mpix = vi->width * (double)vi->height / 1e6;
    int blk = mpix > 3 ? 32 : mpix > 0.6 ? 16 : 8;
    if (fast && blk < 32) blk *= 2;
    int overlap = fast ? 0 : high ? blk / 2 : blk / 4;
    int pel = high && mpix < 2.5 ? 2 : 1;

    VSNode *sup = NULL, *vec[2] = {NULL, NULL}, *out = NULL;
    VSMap *a = args_with("clip", clip);
    set_int(a, "pel", pel);
    set_int(a, "sharp", fast ? 0 : 1);
    set_int(a, "rfilter", 2);
    sup = call_node(s, "mv", "Super", a);
    for (int i = 0; sup && i < 2; i++) {
        a = args_with("super", sup);
        set_int(a, "isb", i == 0);
        set_int(a, "blksize", blk);
        set_int(a, "overlap", overlap);
        set_int(a, "search", fast ? 2 : 4);
        set_int(a, "searchparam", fast ? 1 : 2);
        set_int(a, "truemotion", 1);
        set_int(a, "chroma", !fast);
        vec[i] = call_node(s, "mv", "Analyse", a);
        if (!vec[i]) break;
    }
    if (vec[0] && vec[1]) {
        a = args_with("clip", clip);
        vs->mapSetNode(a, "super", sup, maReplace);
        vs->mapSetNode(a, "mvbw", vec[0], maReplace);
        vs->mapSetNode(a, "mvfw", vec[1], maReplace);
        set_int(a, "num", num);
        set_int(a, "den", den);
        // Drawn animation repeats frames and moves flat areas, so give up on a match
        // sooner; live action blends less to avoid ghosting.
        set_int(a, "thscd1", anime ? 300 : 400);
        set_int(a, "thscd2", anime ? 110 : 130);
        set_int(a, "blend", anime);
        if (fast) {
            set_int(a, "mode", 0);
            out = call_node(s, "mv", "BlockFPS", a);
        } else {
            set_int(a, "mask", high ? 2 : 1);
            out = call_node(s, "mv", "FlowFPS", a);
        }
    }
    vs->freeNode(sup);
    vs->freeNode(vec[0]);
    vs->freeNode(vec[1]);
    return out;
}

static VSNode *to_420(VSScript *s, VSNode *clip, int bits) {
    const VSVideoFormat *f = &vs->getVideoInfo(clip)->format;
    if (f->bitsPerSample == bits && f->subSamplingW == 1 && f->subSamplingH == 1)
        return vs->addNodeRef(clip);
    VSMap *a = args_with("clip", clip);
    set_int(a, "format", bits == 8 ? pfYUV420P8 : pfYUV420P10);
    set_str(a, "dither_type", "ordered");
    return call_node(s, "resize", "Spline36", a);
}

static VSNode *run_svpflow(VSScript *s, VSNode *source, int64_t num, int64_t den, double fps) {
    char path[1100];
    for (int i = 1; i <= 2; i++) {
        char ns[8];
        snprintf(ns, sizeof(ns), "svp%d", i);
        snprintf(path, sizeof(path), "%s/libsvpflow%d_vs.dylib", libdir, i);
        if (load_plugin(s, ns, path)) return NULL;
    }
    int gpu = (int)option_int(s, "gpu", 0, 0, 1);
    // The motion search needs 8-bit 4:2:0. The frames themselves keep 10 bits, so HDR does not band.
    int bits = vs->getVideoInfo(source)->format.bitsPerSample == 8 ? 8 : 10;
    VSNode *clip = to_420(s, source, 8), *full = clip ? to_420(s, source, bits) : NULL;
    if (!full) {
        vs->freeNode(clip);
        return NULL;
    }

    const VSVideoInfo *vi = vs->getVideoInfo(clip);
    int anime = option_is(s, "profile", "anime");
    char super[128], analyse[320], smooth[384];
    // Parameters from Stremio-Kai's svp_anime.vpy and svp_cinema.vpy.
    if (vi->width * (double)vi->height > 6e6) {
        snprintf(super, sizeof(super), "{pel:1,scale:{up:0},gpu:%d,full:false,rc:false}", gpu);
        snprintf(analyse, sizeof(analyse),
                 "{block:{overlap:0},main:{search:{coarse:{distance:-6,bad:{sad:2000}},type:2,"
                 "distance:-6}},refine:[{thsad:%d}]}", anime ? 200 : 250);
    } else {
        // Overlap is 1/8 or 1/4 of a block (1, 2). The refine step halves both, and the CPU renderer
        // only takes an even number of pixels after that, so 16 pixel blocks need 1/4. 8 pixel blocks
        // find the wrong motion more often, also in small videos.
        int block = vi->width >= 1810 ? 32 : 16, overlap = block == 32 && anime ? 1 : 2;
        snprintf(super, sizeof(super), "{pel:1,scale:{up:2},gpu:%d,full:false,rc:false}", gpu);
        snprintf(analyse, sizeof(analyse),
                 "{block:{w:%d,overlap:%d},main:{search:{coarse:{distance:-10,bad:{sad:1800}},type:2,"
                 "distance:-10}},refine:[{thsad:%d}]}", block, overlap, anime ? 220 : 250);
    }
    snprintf(smooth, sizeof(smooth),
             "{rate:{num:%lld,den:%lld,abs:true},algo:%d,mask:{area:100,cover:80},scene:{mode:3,blend:%s,"
             "limits:{m1:1200,m2:2400,scene:3600,zero:100,blocks:35}},block:false}",
             (long long)num, (long long)den, anime ? 13 : 23, anime ? "true" : "false");

    VSNode *out = NULL, *sup = NULL, *vec = NULL;
    int err = 0;
    VSMap *a = args_with("clip", clip);
    set_str(a, "opt", super);
    VSMap *sm = call(s, "svp1", "Super", a), *vm = NULL;
    if (sm) {
        sup = vs->mapGetNode(sm, "clip", 0, &err);
        a = args_with("clip", sup);
        set_int(a, "sdata", vs->mapGetInt(sm, "data", 0, &err));
        vs->mapSetNode(a, "src", clip, maReplace);
        set_str(a, "opt", analyse);
        vm = call(s, "svp1", "Analyse", a);
    }
    if (vm) {
        vec = vs->mapGetNode(vm, "clip", 0, &err);
        a = args_with("clip", full);
        vs->mapSetNode(a, "super", sup, maReplace);
        set_int(a, "sdata", vs->mapGetInt(sm, "data", 0, &err));
        vs->mapSetNode(a, "vectors", vec, maReplace);
        set_int(a, "vdata", vs->mapGetInt(vm, "data", 0, &err));
        set_str(a, "opt", smooth);
        vs->mapSetNode(a, "src", full, maReplace);
        vs->mapSetFloat(a, "fps", fps, maReplace);
        VSNode *raw = call_node(s, "svp2", "SmoothFps", a);
        if (raw) {
            out = assume_fps(s, raw, num, den);
            vs->freeNode(raw);
        }
    }
    vs->freeMap(sm);
    vs->freeMap(vm);
    vs->freeNode(sup);
    vs->freeNode(vec);
    vs->freeNode(clip);
    vs->freeNode(full);
    return out;
}

static int build(VSScript *s) {
    int err = 0;
    VSNode *in = vs->mapGetNode(s->vars, "video_in", 0, &err);
    if (!in) return fail(s, "no video input");
    const VSVideoInfo *vi = vs->getVideoInfo(in);
    double fps = vs->mapGetFloat(s->vars, "container_fps", 0, &err);
    int64_t num = option_int(s, "num", 0, 0, 1000000), den = option_int(s, "den", 1, 1, 1000000);

    if (vi->format.colorFamily != cfYUV || vi->format.sampleType != stInteger) {
        fail(s, "only YUV video can be interpolated");
    } else if (!(fps > 1 && fps < 1000)) {
        fail(s, "the video has no usable frame rate");
    } else if (num && num / (double)den <= fps * 1.01) {
        fail(s, "the video already runs at %.3f fps", fps);
    } else {
        // 23.976 and friends are multiples of 1000/1001.
        int64_t snum = llround(fps * 1000), sden = 1000;
        if (fabs(fps * 1.001 - round(fps * 1.001)) < 0.005 && fabs(fps - round(fps)) > 0.005) {
            snum = llround(fps * 1.001) * 1000;
            sden = 1001;
        }
        if (!num) {
            num = snum * 2;
            den = sden;
        }
        vs->setThreadCount((int)option_int(s, "threads", 0, 0, 64), s->core);
        vs->setMaxCacheSize(option_int(s, "cache", 1024, 128, 16384) << 20, s->core);
        VSNode *clip = assume_fps(s, in, snum, sden);
        // Optional smaller picture to work on. mpv takes the new size from the output.
        int64_t w = option_int(s, "width", 0, 0, vi->width) & ~1, h = option_int(s, "height", 0, 0, vi->height) & ~1;
        if (clip && w >= 64 && h >= 64 && (w < vi->width || h < vi->height)) {
            VSMap *a = args_with("clip", clip);
            set_int(a, "width", w);
            set_int(a, "height", h);
            vs->freeNode(clip);
            clip = call_node(s, "resize", "Bicubic", a);
        }
        if (clip) {
            s->out = option_is(s, "engine", "svpflow") ? run_svpflow(s, clip, num, den, fps)
                                                       : run_mvtools(s, clip, num, den);
            vs->freeNode(clip);
        }
    }
    vs->freeNode(in);
    return s->failed;
}

// ---- VSScript interface, as far as mpv uses it ----

static int VS_CC api_version(void) { return VSSCRIPT_API_VERSION; }
static const VSAPI *VS_CC get_vsapi(int version) { return vs; }

static VSScript *VS_CC create_script(VSCore *core) {
    VSScript *s = calloc(1, sizeof(*s));
    if (!s) return NULL;
    // No autoloading: only plugins this file names may be loaded.
    s->core = core ? core : vs->createCore(ccfDisableAutoLoading);
    s->vars = vs->createMap();
    return s;
}

static VSCore *VS_CC get_core(VSScript *s) { return s->core; }
static int VS_CC evaluate_buffer(VSScript *s, const char *buffer, const char *name) { return build(s); }
static int VS_CC evaluate_file(VSScript *s, const char *name) { return build(s); }
static const char *VS_CC get_error(VSScript *s) { return s->failed ? s->error : NULL; }
static int VS_CC get_exit_code(VSScript *s) { return s->failed; }
static int VS_CC get_variable(VSScript *s, const char *name, VSMap *dst) { return 1; }

static int VS_CC set_variables(VSScript *s, const VSMap *vars) {
    vs->copyMap(vars, s->vars);
    return 0;
}

static VSNode *VS_CC get_output(VSScript *s, int index) {
    return s->out && index == 0 ? vs->addNodeRef(s->out) : NULL;
}

static VSNode *VS_CC get_alpha(VSScript *s, int index) { return NULL; }
static int VS_CC get_alt_mode(VSScript *s, int index) { return 0; }

static void VS_CC free_script(VSScript *s) {
    if (!s) return;
    vs->freeNode(s->out);
    vs->freeMap(s->vars);
    vs->freeCore(s->core);
    free(s);
}

static void VS_CC set_working_dir(VSScript *s, int on) {}

static const VSSCRIPTAPI api = {
    .getAPIVersion = api_version, .getVSAPI = get_vsapi, .createScript = create_script,
    .getCore = get_core, .evaluateBuffer = evaluate_buffer, .evaluateFile = evaluate_file,
    .getError = get_error, .getExitCode = get_exit_code, .getVariable = get_variable,
    .setVariables = set_variables, .getOutputNode = get_output, .getOutputAlphaNode = get_alpha,
    .getAltOutputMode = get_alt_mode, .freeScript = free_script, .evalSetWorkingDir = set_working_dir,
};

VS_API(const VSSCRIPTAPI *) getVSScriptAPI(int version) {
    if (vs) return &api;
    // Loaded on first use, so the app still starts on macOS versions these libraries do not support.
    Dl_info info;
    if (!dladdr((void *)getVSScriptAPI, &info) || !info.dli_fname) return NULL;
    snprintf(libdir, sizeof(libdir), "%s", info.dli_fname);
    char *slash = strrchr(libdir, '/');
    if (!slash) return NULL;
    *slash = 0;
    char path[1100];
    // The core aborts the whole app if its built-in filters are missing, so check first.
    snprintf(path, sizeof(path), "%s/libvapoursynthfilters.dylib", libdir);
    if (access(path, R_OK)) return NULL;
    snprintf(path, sizeof(path), "%s/libvapoursynth.4.dylib", libdir);
    void *lib = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    VSGetVapourSynthAPI get = lib ? (VSGetVapourSynthAPI)dlsym(lib, "getVapourSynthAPI") : NULL;
    if (!get) {
        fprintf(stderr, "interpolation: %s\n", dlerror());
        return NULL;
    }
    vs = get(VAPOURSYNTH_API_VERSION);
    return vs ? &api : NULL;
}

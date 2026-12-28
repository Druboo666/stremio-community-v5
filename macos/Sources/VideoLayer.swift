import AppKit
import OpenGL.GL3

private func mpvGetProcAddress(_ ctx: UnsafeMutableRawPointer?, _ name: UnsafePointer<CChar>?) -> UnsafeMutableRawPointer? {
    guard let name else { return nil }
    let symbol = CFStringCreateWithCString(kCFAllocatorDefault, name, CFStringBuiltInEncodings.ASCII.rawValue)
    let bundle = CFBundleGetBundleWithIdentifier("com.apple.opengl" as CFString)
    return CFBundleGetFunctionPointerForName(bundle, symbol)
}

private let openGLAPIType = strdup("opengl")

/// Renders mpv frames with the libmpv OpenGL render API (the same approach IINA uses).
/// The web view sits on top with a transparent background.
final class VideoLayer: CAOpenGLLayer {
    private unowned let mpv: MPVController
    private var renderContext: OpaquePointer?
    private var glContext: CGLContextObj?
    private let flagLock = NSLock()
    private let renderLock = NSLock()
    private var frameReady = false
    private var forceRender = true
    /// Framebuffers Core Animation has handed us: attached texture, its width and the frame it was last used in.
    private var poolBuffers: [GLuint: (texture: GLuint, width: GLint, lastFrame: Int)] = [:]
    private var emptiedBuffers = Set<GLuint>()
    private var frameCount = 0
    private var reclaimEnabled = true

    init(mpv: MPVController) {
        self.mpv = mpv
        super.init()
        isAsynchronous = true
        isOpaque = true
        backgroundColor = NSColor.black.cgColor
        needsDisplayOnBoundsChange = true
    }

    override init(layer: Any) {
        let other = layer as! VideoLayer
        mpv = other.mpv
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    override var bounds: CGRect {
        didSet { requestRedraw() }
    }

    func requestRedraw() {
        flagLock.lock()
        forceRender = true
        flagLock.unlock()
    }

    override func copyCGLPixelFormat(forDisplayMask mask: UInt32) -> CGLPixelFormatObj {
        let profile = CGLPixelFormatAttribute(rawValue: UInt32(kCGLOGLPVersion_3_2_Core.rawValue))
        let end = CGLPixelFormatAttribute(rawValue: 0)
        let candidates: [[CGLPixelFormatAttribute]] = [
            [kCGLPFAOpenGLProfile, profile, kCGLPFAAccelerated, kCGLPFADoubleBuffer,
             kCGLPFAAllowOfflineRenderers, kCGLPFASupportsAutomaticGraphicsSwitching, end],
            [kCGLPFAOpenGLProfile, profile, kCGLPFADoubleBuffer, kCGLPFAAllowOfflineRenderers, end],
            [kCGLPFADoubleBuffer, end],
        ]
        for attrs in candidates {
            var pix: CGLPixelFormatObj?
            var count: GLint = 0
            if CGLChoosePixelFormat(attrs, &pix, &count) == kCGLNoError, let pix {
                return pix
            }
        }
        Log.error("[VIDEO]: No suitable OpenGL pixel format")
        return super.copyCGLPixelFormat(forDisplayMask: mask)
    }

    override func copyCGLContext(forPixelFormat pf: CGLPixelFormatObj) -> CGLContextObj {
        let ctx = super.copyCGLContext(forPixelFormat: pf)
        var swap: GLint = 1
        CGLSetParameter(ctx, kCGLCPSwapInterval, &swap)
        CGLEnable(ctx, kCGLCEMPEngine)
        CGLSetCurrentContext(ctx)
        glContext = ctx
        createRenderContext()
        return ctx
    }

    private func createRenderContext() {
        guard renderContext == nil, let handle = mpv.handle else { return }
        var initParams = mpv_opengl_init_params(get_proc_address: mpvGetProcAddress, get_proc_address_ctx: nil)
        var ctx: OpaquePointer?
        let rc = withUnsafeMutablePointer(to: &initParams) { ip -> Int32 in
            var params = [
                mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: UnsafeMutableRawPointer(openGLAPIType)),
                mpv_render_param(type: MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, data: UnsafeMutableRawPointer(ip)),
                mpv_render_param(),
            ]
            return mpv_render_context_create(&ctx, handle, &params)
        }
        guard rc >= 0, let ctx else {
            Log.error("[VIDEO]: mpv_render_context_create failed: \(String(cString: mpv_error_string(rc)))")
            return
        }
        renderContext = ctx
        mpv_render_context_set_update_callback(ctx, { p in
            guard let p else { return }
            Unmanaged<VideoLayer>.fromOpaque(p).takeUnretainedValue().frameAvailable()
        }, Unmanaged.passUnretained(self).toOpaque())
        Log.info("[VIDEO]: OpenGL render context ready")
    }

    /// Called on an mpv thread; must not call back into mpv.
    private func frameAvailable() {
        flagLock.lock()
        frameReady = true
        flagLock.unlock()
    }

    override func canDraw(inCGLContext ctx: CGLContextObj, pixelFormat pf: CGLPixelFormatObj,
                          forLayerTime t: CFTimeInterval, displayTime ts: UnsafePointer<CVTimeStamp>?) -> Bool {
        flagLock.lock()
        defer { flagLock.unlock() }
        return frameReady || forceRender
    }

    override func draw(inCGLContext ctx: CGLContextObj, pixelFormat pf: CGLPixelFormatObj,
                       forLayerTime t: CFTimeInterval, displayTime ts: UnsafePointer<CVTimeStamp>?) {
        flagLock.lock()
        frameReady = false
        forceRender = false
        flagLock.unlock()

        renderLock.lock()
        defer { renderLock.unlock() }
        CGLSetCurrentContext(ctx)

        var fbo: GLint = 0
        glGetIntegerv(GLenum(GL_DRAW_FRAMEBUFFER_BINDING), &fbo)
        var viewport = [GLint](repeating: 0, count: 4)
        glGetIntegerv(GLenum(GL_VIEWPORT), &viewport)

        reclaimAbandonedBuffers(current: GLuint(bitPattern: fbo))

        if let rc = renderContext {
            mpv_render_context_update(rc)
            var target = mpv_opengl_fbo(fbo: Int32(fbo), w: Int32(viewport[2]), h: Int32(viewport[3]), internal_format: 0)
            var flip: CInt = 1
            withUnsafeMutablePointer(to: &target) { tp in
                withUnsafeMutablePointer(to: &flip) { fp in
                    var params = [
                        mpv_render_param(type: MPV_RENDER_PARAM_OPENGL_FBO, data: UnsafeMutableRawPointer(tp)),
                        mpv_render_param(type: MPV_RENDER_PARAM_FLIP_Y, data: UnsafeMutableRawPointer(fp)),
                        mpv_render_param(),
                    ]
                    _ = mpv_render_context_render(rc, &params)
                }
            }
        } else {
            glClearColor(0, 0, 0, 1)
            glClear(GLbitfield(GL_COLOR_BUFFER_BIT))
        }
        super.draw(inCGLContext: ctx, pixelFormat: pf, forLayerTime: t, displayTime: ts)
        if let rc = renderContext { mpv_render_context_report_swap(rc) }
    }

    /// CAOpenGLLayer builds a new set of screen-sized buffers after a pause or a size change. On some
    /// drivers the textures of the old set are never deleted from our context, and each one keeps its
    /// IOSurface and video memory alive. Shrink those that have left the rotation to a single pixel. The
    /// GL names stay valid, so a late delete by Core Animation is still harmless.
    /// Other drivers do delete them, and then OpenGL gives the same names to new objects, ours or mpv's.
    private func reclaimAbandonedBuffers(current fbo: GLuint) {
        guard reclaimEnabled, fbo != 0 else { return }
        frameCount += 1
        let rectangle = GLenum(GL_TEXTURE_RECTANGLE)
        var bound: GLint = 0
        glGetIntegerv(GLenum(GL_TEXTURE_BINDING_RECTANGLE), &bound)
        defer { glBindTexture(rectangle, GLuint(bitPattern: bound)) }

        let texture = attachedTexture(GLenum(GL_DRAW_FRAMEBUFFER))
        guard texture != 0 else { return }
        if let known = poolBuffers[fbo], known.texture == texture, !emptiedBuffers.contains(fbo) {
            poolBuffers[fbo]!.lastFrame = frameCount
        } else {
            guard let width = rectangleWidth(texture) else { return }
            if width == 1, emptiedBuffers.contains(fbo) {
                // Not expected; stop rather than risk a stale picture.
                Log.error("[VIDEO]: An emptied layer buffer came back into use; reclaiming is off")
                reclaimEnabled = false
                return
            }
            emptiedBuffers.remove(fbo)
            poolBuffers[fbo] = (texture, width, frameCount)
        }

        guard frameCount % 30 == 0 else { return }
        let abandoned = poolBuffers.filter { frameCount - $0.value.lastFrame > 120 }
        guard !abandoned.isEmpty else { return }
        var readBuffer: GLint = 0
        glGetIntegerv(GLenum(GL_READ_FRAMEBUFFER_BINDING), &readBuffer)
        for (key, buffer) in abandoned {
            poolBuffers[key] = nil
            guard glIsFramebuffer(key) != 0 else { continue }
            glBindFramebuffer(GLenum(GL_READ_FRAMEBUFFER), key)
            guard attachedTexture(GLenum(GL_READ_FRAMEBUFFER)) == buffer.texture,
                  rectangleWidth(buffer.texture) == buffer.width else { continue }
            glTexImage2D(rectangle, 0, GL_RGBA8, 1, 1, 0, GLenum(GL_BGRA), GLenum(GL_UNSIGNED_INT_8_8_8_8_REV), nil)
            emptiedBuffers.insert(key)
        }
        glBindFramebuffer(GLenum(GL_READ_FRAMEBUFFER), GLuint(bitPattern: readBuffer))
    }

    /// The texture drawn into by the framebuffer bound to `target`, or 0.
    private func attachedTexture(_ target: GLenum) -> GLuint {
        var type: GLint = 0
        var name: GLint = 0
        let color = GLenum(GL_COLOR_ATTACHMENT0)
        glGetFramebufferAttachmentParameteriv(target, color, GLenum(GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE), &type)
        guard type == GL_TEXTURE else { return 0 }
        glGetFramebufferAttachmentParameteriv(target, color, GLenum(GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME), &name)
        return GLuint(bitPattern: name)
    }

    /// Binds a rectangle texture and returns its width; nil for any other kind of texture.
    private func rectangleWidth(_ texture: GLuint) -> GLint? {
        let rectangle = GLenum(GL_TEXTURE_RECTANGLE)
        guard glIsTexture(texture) != 0 else { return nil }
        while glGetError() != GLenum(GL_NO_ERROR) {}
        glBindTexture(rectangle, texture)
        guard glGetError() == GLenum(GL_NO_ERROR) else { return nil }
        var width: GLint = 0
        glGetTexLevelParameteriv(rectangle, 0, GLenum(GL_TEXTURE_WIDTH), &width)
        return width
    }

    /// Frees the render context; must run before mpv_terminate_destroy.
    func destroy() {
        renderLock.lock()
        defer { renderLock.unlock() }
        guard let rc = renderContext else { return }
        renderContext = nil
        mpv_render_context_set_update_callback(rc, nil, nil)
        if let ctx = glContext {
            CGLLockContext(ctx)
            CGLSetCurrentContext(ctx)
            mpv_render_context_free(rc)
            CGLUnlockContext(ctx)
        } else {
            mpv_render_context_free(rc)
        }
    }
}

final class VideoView: NSView {
    let videoLayer: VideoLayer

    init(mpv: MPVController) {
        videoLayer = VideoLayer(mpv: mpv)
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    override func makeBackingLayer() -> CALayer { videoLayer }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        videoLayer.contentsScale = window?.backingScaleFactor ?? 2
        videoLayer.requestRedraw()
    }

    // The web view handles all input.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

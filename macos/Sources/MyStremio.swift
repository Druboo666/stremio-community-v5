import AppKit

/// Glue for the bundled MyStremio interface: which scripts it needs and the page
/// side of features that the Windows shell implements natively.
enum MyStremio {
    static var bundle: URL { Paths.resources.appendingPathComponent("mystremio", isDirectory: true) }
    static var webui: URL { bundle.appendingPathComponent("webui", isDirectory: true) }
    static var data: URL { Paths.support.appendingPathComponent("mystremio", isDirectory: true) }
    static var isBundled: Bool {
        FileManager.default.fileExists(atPath: webui.appendingPathComponent("index.html").path)
    }

    /// Order matters: it is the order the Windows shell injects them in.
    static let modules = [
        "startup_guard", "route_change", "bootstrap", "scroll_restore", "board_row_nav", "player_glass",
        "dead_player_nav", "player_loading", "liquid_glass_nav", "hero_loading", "deep_link",
        "continue_watching_posters", "continue_watching_play", "audio_sync", "subtitle_sync", "library_folders",
        "addon_manager", "addon_soft_disable", "metadata_meta_gate", "discord_presence", "settings_ui",
        "ui_scale", "api_key_settings", "api_keys_hub", "playback_bootstrap", "stream_cache",
        "playback_api", "seek_buffer", "volume_persist", "player_disable_hold_speed", "track_label_fix",
        "search_suggestions", "mpv_settings_bridge", "nuvio_manager",
    ]

    /// What the bundled UI may do on top of the default allow-lists in Settings.
    static let commands: Set<String> = ["seek", "script-message", "keydown", "keyup", "change-list"]
    static let properties: Set<String> = [
        "sub-ass-override", "cache-secs", "demuxer-readahead-secs", "back-buffer",
        "demuxer-seekable-cache", "demuxer-max-bytes", "glsl-shaders", "glsl-shader-opts", "brightness", "contrast",
        "gamma", "saturation", "vf", "blend-subtitles",
    ]

    static func scripts(origin: String, store: CustomStore) -> [String] {
        let modules = ["preboot"] + self.modules
        var out = [Scripts.webviewShim(origin: origin), Scripts.keydown, Scripts.fullscreenPolyfill,
                   guarded(origin, store.restoreScript()), guarded(origin, shell), guarded(origin, versions)]
        for name in modules {
            let file = "custom_\(name).js"
            guard let js = try? String(contentsOf: bundle.appendingPathComponent("modules/\(file)"), encoding: .utf8) else {
                Log.error("[MYSTREMIO]: Missing module \(file)")
                continue
            }
            // WebKit hides the details of errors in injected scripts, so report them here.
            let reported = "try {\n\(js)\n} catch (e) { console.error('[StremioCustom] \(file):', String(e), e && e.stack); }"
            out.append(guarded(origin, reported) + "\n//# sourceURL=mystremio/\(file)")
        }
        out.append(guarded(origin, afterModules))
        return out
    }

    /// For the version list on the Help page.
    private static var versions: String {
        let api = Int(mpv_client_api_version())
        return "window.__mystremioVersions = \(JSON.string(["mpv": MPVController.version, "libmpv": "\(api >> 16).\(api & 0xffff)"]));"
    }

    /// Pages outside the web UI (add-on sites, sign-in) must not see any of this.
    private static func guarded(_ origin: String, _ js: String) -> String {
        "if (window.top === window && location.origin === \(Scripts.jsString(origin))) {\n\(js)\n}"
    }

    /// Lets modules see and rewrite shell traffic, and sends shortcuts to mpv's input.conf.
    private static let shell = """
    (function() {
      var webview = window.chrome.webview, nativePost = webview.postMessage.bind(webview);
      window.__mystremioNativePostMessage = nativePost;
      webview.postMessage = function(message) {
        try { document.dispatchEvent(new CustomEvent('stremio-shell-outgoing', { detail: message })); } catch (e) {}
        if (typeof window.__stremioRewriteShellOutgoing === 'function') {
          try { message = window.__stremioRewriteShellOutgoing(message) || message; } catch (e) {}
        }
        return nativePost(message);
      };
      webview.addEventListener('message', function(ev) {
        if (typeof window.__stremioRewriteShellIncoming !== 'function') return;
        try {
          var next = window.__stremioRewriteShellIncoming(ev.data);
          if (next != null) ev.data = next;
        } catch (e) {}
      });
      window.qt = { webChannelTransport: { send: function(m) { return webview.postMessage(m); } } };
      webview.addEventListener('message', function(ev) {
        var t = window.qt && window.qt.webChannelTransport;
        if (t && t.onmessage) t.onmessage(ev);
      });

      // Combinations with Control or Option, and Tab, belong to mpv while a video is open.
      var named = { Space: 'space', Tab: 'tab', Enter: 'enter', Backspace: 'bs', ArrowUp: 'up', ArrowDown: 'down',
                    ArrowLeft: 'left', ArrowRight: 'right', Equal: '+', Minus: '-', BracketLeft: '[', BracketRight: ']',
                    Comma: ',', Period: '.', Slash: '/', Backquote: '`' };
      window.addEventListener('keydown', function(e) {
        if (e.metaKey || !/^#\\/player/.test(location.hash)) return;
        var t = e.target;
        if (t && (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName))) return;
        var fkey = /^F([1-9]|1[0-9])$/.test(e.code) && e.code !== 'F5' && e.code !== 'F11';
        if (!e.ctrlKey && !e.altKey && !fkey && e.code !== 'Tab') return;
        // Stremio's own: shortcut list, gamepad guide, history.
        if (e.ctrlKey && !e.altKey && !e.shiftKey && /^(Slash|KeyG|Backspace)$/.test(e.code)) return;
        var m = /^(?:Key([A-Z])|Digit([0-9]))$/.exec(e.code);
        var key = m ? (m[1] || m[2]).toLowerCase() : named[e.code] || (/^F[0-9]+$/.test(e.code) ? e.code.toLowerCase() : '');
        if (!key) return;
        e.preventDefault();
        e.stopImmediatePropagation();
        nativePost(JSON.stringify({ args: ['mpv-command',
          ['keypress', (e.ctrlKey ? 'ctrl+' : '') + (e.altKey ? 'alt+' : '') + (e.shiftKey ? 'shift+' : '') + key]] }));
      }, true);

      document.addEventListener('contextmenu', function(e) {
        if (!/^(INPUT|TEXTAREA)$/.test(e.target && e.target.tagName)) { e.preventDefault(); e.stopPropagation(); }
      });
    })();
    """

    private static let afterModules = """
    ['PlayerGlass', 'PlayerLoading', 'HeroLoading', 'PlayerTransparency', 'Playback', 'VolumePersist', 'AudioSync',
     'SubtitleSync', 'LibraryFolders', 'AddonManager', 'AddonSoftDisable', 'MetadataMetaGate',
     'ApiKeySettings', 'MpvSettingsBridge', 'NuvioManager'
    ].map(function(n) { return '__stremioCustom' + n + 'Ensure'; }).concat('__stremioDisableHoldSpeedEnsure')
     .forEach(function(name) {
      try { if (typeof window[name] === 'function') window[name](); }
      catch (e) { console.error('[StremioCustom] ' + name + ' failed', e); }
    });
    """

    /// Opens a torrent (magnet link or .torrent bytes) through the web UI's own core.
    static func openTorrent(_ torrent: Any) -> String {
        """
        document.dispatchEvent(new CustomEvent('stremio-custom-play-intent', { detail: 60000 }));
        window.services.core.transport.dispatch({ action: 'StreamingServer',
          args: { action: 'CreateTorrent', args: \(JSON.string(torrent)) } }); true
        """
    }

    /// Plays a local file: the player route takes the stream as zlib-compressed, base64-encoded JSON.
    static func playFile(_ url: URL) -> String {
        """
        (async function() {
          var json = \(Scripts.jsString(JSON.string(["url": url.absoluteString, "name": url.lastPathComponent])));
          var zip = new Blob([json]).stream().pipeThrough(new CompressionStream('deflate'));
          var bytes = new Uint8Array(await new Response(zip).arrayBuffer());
          document.dispatchEvent(new CustomEvent('stremio-custom-play-intent'));
          location.hash = '#/player/' + encodeURIComponent(btoa(String.fromCharCode.apply(null, bytes)));
        })(); true
        """
    }
}

/// The sleep timer's last step. Shutting down always shows a countdown that can be cancelled.
enum PowerAction {
    private static let seconds = 60

    static func run(_ action: String, window: NSWindow?) -> Bool {
        switch action {
        case "close": DispatchQueue.main.async { NSApp.terminate(nil) }
        case "sleep":
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            p.arguments = ["sleepnow"]
            return (try? p.run()) != nil
        case "shutdown": confirm("Shut Down", kAEShutDown, window)
        case "restart": confirm("Restart", kAERestart, window)
        default: return false
        }
        return true
    }

    private static func confirm(_ title: String, _ event: AEEventID, _ window: NSWindow?) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "The sleep timer has ended"
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "\(title) Now")
        var left = seconds
        let update = { alert.informativeText = "\(title) in \(left) seconds." }
        update()
        let timer = Timer(timeInterval: 1, repeats: true) { _ in
            left -= 1
            update()
            if left <= 0 { window.endSheet(alert.window, returnCode: .alertSecondButtonReturn) }
        }
        RunLoop.main.add(timer, forMode: .common)
        alert.beginSheetModal(for: window) { answer in
            timer.invalidate()
            if answer == .alertSecondButtonReturn { send(event) }
        }
    }

    /// Same request as the Apple menu, so other apps can still ask to save.
    private static func send(_ event: AEEventID) {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.loginwindow")
        let e = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: event, targetDescriptor: target,
                                       returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        do { _ = try e.sendEvent(options: .noReply, timeout: 5) } catch {
            Log.error("[APP]: Power request refused: \(error.localizedDescription)")
        }
    }
}

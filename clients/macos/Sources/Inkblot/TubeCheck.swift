#if DEBUG
  import SwiftUI
  import WebKit

  extension Workspace {
    @MainActor func tubeCheck() async {
      guard isRegression else { exit(111) }
      let example = Embed(
        kind: .youtube, title: "YouTube API example",
        address: "https://www.youtube.com/watch?v=M7lc1UVf-VE")
      create(body: "# YouTube\n" + example.source + "\n")
      try? await Task.sleep(for: .seconds(1))
      guard let v = controller.view as? RichView, let host = v.cards.values.first,
        host.window != nil
      else { exit(112) }
      host.rootView.playback.playing = true
      func find(_ root: NSView) -> WKWebView? {
        if let web = root as? WKWebView { return web }
        return root.subviews.compactMap { find($0) }.first
      }
      var first: Double?
      for _ in 0..<20 {
        try? await Task.sleep(for: .seconds(1))
        guard let web = find(host) else { continue }
        let state =
          try? await web.evaluateJavaScript(
            """
            (()=>{const v=document.querySelector('video'); if(v)v.muted=true;
            return [v?.currentTime??-1,v?.readyState??-1,v?.paused??true,
            v?.videoWidth??0,v?.videoHeight??0,v?.getVideoPlaybackQuality?.().totalVideoFrames??0, location.hostname]})()
            """) as? [Any]
        if let state {
          NSLog("Tube %@ %@", String(describing: state), web.url?.host ?? "no load")
          if let t = state[0] as? Double, t >= 0, (state[1] as? Int ?? 0) >= 3,
            state[2] as? Bool == false, (state[3] as? Int ?? 0) > 0
          {
            if let first, t - first > 2 {
              print("Public sample playback advanced")
              exit(0)
            }
            if first == nil { first = t }
          }
        }
      }
      print("Public sample playback unconfirmed")
      exit(113)
    }
  }
#endif

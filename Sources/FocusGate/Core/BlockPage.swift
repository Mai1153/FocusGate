import Foundation

/// Renders the page shown in place of a blocked website.
enum BlockPage {
    enum Status {
        case generic
        case free(url: String)
        case fullBlock(until: Date?, now: Date)
        case cooldown(remaining: TimeInterval, until: Date, now: Date)
        case exhausted(max: Int)
        case available(limit: LimitConfig, left: Int?)
    }

    struct Model {
        let host: String?
        let ruleName: String?
        let status: Status
        let token: String
        let attempts: Int
    }

    private static let prompts = [
        "Was wolltest du eigentlich gerade erledigen?",
        "Einmal tief durchatmen. Brauchst du das wirklich – oder ist es nur Gewohnheit?",
        "Langeweile ist der Anfang guter Ideen.",
        "Du hast dich bewusst für diese Pause entschieden. Bleib dabei.",
        "Steh kurz auf, streck dich und trink ein Glas Wasser.",
        "Die nächsten Minuten gehören dir – nicht dem Feed.",
        "Schreib jemandem, den du magst – statt zu scrollen.",
        "Was würde dein zukünftiges Ich jetzt tun?",
    ]

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private static func jsString(_ s: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[\"\"]".utf8)
        let arr = String(decoding: data, as: UTF8.self)
        return String(arr.dropFirst().dropLast()).replacingOccurrences(of: "</", with: "<\\/")
    }

    static func render(_ m: Model) -> String {
        let host = esc(m.host ?? "Diese Webseite")
        let prompt = esc(prompts.randomElement() ?? "")
        var icon = "🛡️"
        var title = "\(host) ist blockiert"
        var body = ""
        var script = ""

        switch m.status {
        case .generic:
            title = "Diese Seite ist blockiert"
            body = "<p class=\"muted\">FocusGate hat diese Webseite blockiert.</p>"

        case .free(let url):
            icon = "✅"
            title = "\(host) ist wieder verfügbar"
            body = "<p class=\"muted\">Du wirst weitergeleitet …</p><a class=\"btn primary\" href=\"\(esc(url))\">Weiter</a>"
            script = "setTimeout(function(){ location.replace(\(jsString(url))); }, 600);"

        case .fullBlock(let until, let now):
            icon = "⛔️"
            if let until {
                body = "<p class=\"big\">Gesperrt bis <strong>\(esc(Fmt.smart(until, now: now)))</strong></p>"
                body += "<p class=\"muted\">Noch \(esc(Fmt.longDuration(until.timeIntervalSince(now))))</p>"
                let secs = Int(until.timeIntervalSince(now)) + 2
                if secs < 6 * 3600 { script = "setTimeout(function(){ location.reload(); }, \(secs * 1000));" }
            } else {
                body = "<p class=\"big\">Diese Seite ist dauerhaft gesperrt.</p>"
            }

        case .cooldown(let remaining, let until, let now):
            icon = "⏳"
            title = "\(host) ist gerade gesperrt"
            body = """
            <p class="big">Cooldown läuft</p>
            <div class="timer" id="cd">\(Fmt.countdown(remaining))</div>
            <p class="muted">Wieder entsperrbar \(esc(Fmt.smart(until, now: now)))</p>
            """
            script = """
            var left = \(Int(remaining.rounded(.up)));
            function fmt(s){ var h=Math.floor(s/3600), m=Math.floor((s%3600)/60), x=s%60;
              return (h>0? h+':' + String(m).padStart(2,'0') : m) + ':' + String(x).padStart(2,'0'); }
            setInterval(function(){ left--; if(left<=0){ location.reload(); } else { document.getElementById('cd').textContent = fmt(left); } }, 1000);
            """

        case .exhausted(let max):
            icon = "🌙"
            title = "Für heute ist Schluss"
            body = """
            <p class="big">Du hast alle \(max) Entsperrungen für \(host) heute aufgebraucht.</p>
            <p class="muted">Morgen geht's wieder. Gönn dir etwas anderes Schönes.</p>
            """

        case .available(let limit, let left):
            icon = "⏱️"
            title = "\(host) ist gesperrt"
            var buttons = ""
            if limit.allowsPreset {
                for minutes in limit.presetMinutes.sorted() {
                    buttons += "<button class=\"btn primary unlock\" disabled data-min=\"\(minutes)\">\(esc(Fmt.minutes(minutes)))</button>"
                }
            }
            var custom = ""
            if limit.allowsCustom {
                custom = """
                <div class="custom">
                  <label>Eigene Dauer:
                    <input id="custom" type="number" min="1" max="\(limit.maxCustomMinutes)" value="\(min(5, limit.maxCustomMinutes))"> Min
                  </label>
                  <button class="btn primary unlock" disabled data-custom="1">Entsperren</button>
                  <div class="muted small">Maximal \(esc(Fmt.minutes(limit.maxCustomMinutes)))</div>
                </div>
                """
            }
            var info: [String] = []
            if let left { info.append(left == 1 ? "Noch 1 Entsperrung heute" : "Noch \(left) Entsperrungen heute") }
            if limit.cooldownMinutes > 0 { info.append("danach \(Fmt.minutes(limit.cooldownMinutes)) Cooldown") }
            let pause = max(0, limit.pauseSeconds)
            body = """
            <div id="pause" class="pause \(pause == 0 ? "hidden" : "")">
              <div class="breath"></div>
              <p>Kurz innehalten … <span id="pausecount">\(pause)</span></p>
            </div>
            <p class="big">Möchtest du \(host) wirklich öffnen?</p>
            <div class="buttons">\(buttons)</div>
            \(custom)
            <p class="muted small">\(esc(info.joined(separator: " · ")))</p>
            <p class="error" id="err"></p>
            <button class="btn ghost" id="no">Nein, lieber nicht</button>
            """
            script = """
            var TOKEN = \(jsString(m.token));
            var MAX = \(limit.maxCustomMinutes);
            var pause = \(pause);
            function enable(){ document.querySelectorAll('.unlock').forEach(function(b){ b.disabled = false; });
              document.getElementById('pause').classList.add('done'); }
            if (pause <= 0) { enable(); } else {
              var iv = setInterval(function(){ pause--; document.getElementById('pausecount').textContent = Math.max(pause,0);
                if (pause <= 0) { clearInterval(iv); enable(); } }, 1000);
            }
            function unlock(min){
              document.getElementById('err').textContent = '';
              fetch('/api/unlock', {method:'POST', headers:{'Content-Type':'application/json'}, body: JSON.stringify({token: TOKEN, minutes: min})})
                .then(function(r){ return r.json(); })
                .then(function(j){ if (j.ok) { location.replace(j.redirect); } else { document.getElementById('err').textContent = j.error || 'Fehler'; } })
                .catch(function(){ document.getElementById('err').textContent = 'FocusGate ist nicht erreichbar.'; });
            }
            document.querySelectorAll('.unlock').forEach(function(b){
              b.addEventListener('click', function(){
                if (b.dataset.custom) {
                  var v = parseInt(document.getElementById('custom').value, 10);
                  if (!(v >= 1 && v <= MAX)) { document.getElementById('err').textContent = 'Bitte 1 bis ' + MAX + ' Minuten wählen.'; return; }
                  unlock(v);
                } else { unlock(parseInt(b.dataset.min, 10)); }
              });
            });
            document.getElementById('no').addEventListener('click', function(){
              document.querySelector('.card').innerHTML = '<div class="icon">💪</div><h1>Gute Entscheidung!</h1><p class="muted">Du kannst diesen Tab jetzt schließen.</p>';
            });
            """
        }

        let rule = m.ruleName.map { "<p class=\"rule\">Blocker: \(esc($0))</p>" } ?? ""
        let attempts = m.attempts > 0 ? "<p class=\"muted small\">Heute \(m.attempts)× versucht</p>" : ""

        return """
        <!DOCTYPE html>
        <html lang="de">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>Blockiert – FocusGate</title>
        <style>
        :root { color-scheme: light dark; --bg1:#eef2ff; --bg2:#fdf2f8; --card:rgba(255,255,255,.78); --text:#1f2937; --muted:#6b7280; --accent:#4f46e5; --border:rgba(0,0,0,.08); }
        @media (prefers-color-scheme: dark) { :root { --bg1:#0f172a; --bg2:#1e1b4b; --card:rgba(30,41,59,.72); --text:#f1f5f9; --muted:#94a3b8; --accent:#818cf8; --border:rgba(255,255,255,.08); } }
        * { box-sizing: border-box; }
        body { margin:0; min-height:100vh; display:flex; align-items:center; justify-content:center; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif; color:var(--text); background: radial-gradient(circle at 20% 20%, var(--bg2), transparent 60%), linear-gradient(135deg, var(--bg1), var(--bg2)); }
        .card { width:min(560px, 92vw); padding:44px 40px; border-radius:28px; background:var(--card); border:1px solid var(--border); backdrop-filter: blur(20px); -webkit-backdrop-filter: blur(20px); box-shadow: 0 30px 80px rgba(0,0,0,.18); text-align:center; }
        .icon { font-size:56px; margin-bottom:8px; }
        h1 { font-size:26px; margin:6px 0 4px; letter-spacing:-.02em; }
        .rule { color:var(--muted); margin:0 0 18px; font-size:14px; }
        .big { font-size:18px; margin:18px 0 6px; }
        .muted { color:var(--muted); }
        .small { font-size:13px; }
        .prompt { margin:22px 0 0; font-style:italic; color:var(--muted); }
        .timer { font-size:54px; font-weight:700; font-variant-numeric: tabular-nums; margin:8px 0; color:var(--accent); }
        .buttons { display:flex; gap:10px; justify-content:center; flex-wrap:wrap; margin:18px 0 6px; }
        .btn { appearance:none; border:none; border-radius:999px; padding:11px 20px; font-size:15px; font-weight:600; cursor:pointer; text-decoration:none; display:inline-block; transition: transform .1s, opacity .2s; }
        .btn:active { transform: scale(.97); }
        .btn.primary { background:var(--accent); color:white; }
        .btn.ghost { background:transparent; color:var(--muted); margin-top:14px; }
        .btn:disabled { opacity:.35; cursor:not-allowed; }
        .custom { margin:12px 0; }
        .custom input { width:70px; padding:8px; border-radius:10px; border:1px solid var(--border); background:transparent; color:var(--text); font-size:15px; text-align:center; }
        .custom .btn { margin-left:8px; }
        .error { color:#ef4444; min-height:1em; font-size:14px; }
        .pause { margin:10px auto 0; transition: opacity .6s, max-height .6s; max-height:200px; overflow:hidden; }
        .pause.done, .pause.hidden { opacity:0; max-height:0; }
        .breath { width:64px; height:64px; margin:6px auto 8px; border-radius:50%; background:var(--accent); opacity:.6; animation: breath 4s ease-in-out infinite; }
        @keyframes breath { 0%,100% { transform: scale(.6); opacity:.35; } 50% { transform: scale(1); opacity:.8; } }
        .brand { margin-top:26px; font-size:12px; color:var(--muted); letter-spacing:.08em; text-transform:uppercase; }
        </style>
        </head>
        <body>
        <div class="card">
          <div class="icon">\(icon)</div>
          <h1>\(title)</h1>
          \(rule)
          \(body)
          <p class="prompt">\(prompt)</p>
          \(attempts)
          <div class="brand">FocusGate</div>
        </div>
        <script>\(script)</script>
        </body>
        </html>
        """
    }
}

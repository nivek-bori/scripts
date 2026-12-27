// Run from the project root with swift action_require_progress_proof/tests/clover.swift.
// Exercise the two-step proof page in off-screen WebKit with an isolated, non-persistent message handler.
// Set CLOVER_SCREENSHOTS to a folder to save pictures of both steps, the check in progress and the preview there.
import AppKit
import WebKit

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data(("FAIL  " + reason + "\n").utf8))
    exit(1)
}

@MainActor
final class CloverTest: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    var messages: [[String: Any]] = []
    var resizes: [Double] = []
    var plannedCount = 0
    var readyBeforeResize = false
    var follow = true
    var started = false
    var page: WKWebView!
    var window: NSWindow!

    func start() throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(self, name: "focusProof")
        let dir = URL(fileURLWithPath: "action_require_progress_proof", isDirectory: true)
        let font = try Data(contentsOf: dir.appendingPathComponent("assets/dm-sans.woff2"))
        let html = try String(contentsOf: dir.appendingPathComponent("clover.html"), encoding: .utf8)
        page = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 720), configuration: config)
        page.setValue(false, forKey: "drawsBackground")      // the panel window is transparent, as in Hammerspoon
        page.navigationDelegate = self
        // Off screen, so WebKit keeps laying out and observing sizes as it does in the real window.
        window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 520, height: 720),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = page
        window.orderFrontRegardless()
        page.loadHTMLString(html.replacingOccurrences(of: "__DM_SANS_BASE64__", with: font.base64EncodedString()), baseURL: nil)
    }

    // Keep this consistent with the initial load allowed by the Hammerspoon adapter.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard !started, action.navigationType == .other, action.request.url?.absoluteString == "about:blank",
              action.targetFrame?.isMainFrame != false else { fail("unexpected navigation: \(action)") }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard !started, response.isForMainFrame, response.response.url?.absoluteString == "about:blank"
        else { fail("unexpected response: \(response)") }
        decisionHandler(.allow)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let body = message.body as? [String: Any] {
            if body["action"] as? String == "resize" {
                guard body.count == 2, let height = (body["height"] as? NSNumber)?.doubleValue,
                      height >= 200, height <= 4000 else { fail("bad resize message \(body)") }
                if !started { fail("resize before ready") }
                readyBeforeResize = true
                resizes.append(height)
                // Follow the page's height, as view.lua does.
                if follow { window.setContentSize(NSSize(width: page.frame.width, height: min(height, 1200))) }
                return
            }
            if body["action"] as? String == "planned" {
                guard body.count == 1 else { fail("bad planned message \(body)") }
                plannedCount += 1
                return
            }
            messages.append(body)
            return
        }
        guard message.body as? String == "ready", !started else { fail("unexpected bridge message") }
        started = true
        Task {
            do { try await exercise() }
            catch { fail(String(describing: error)) }
        }
    }

    @discardableResult
    func js(_ body: String) async throws -> Any? {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Any?, Error>) in
            page.callAsyncJavaScript(helpers + body, arguments: [:], in: nil, in: .page) { result in
                switch result {
                case .success(let value): continuation.resume(returning: value)
                case .failure(let error): continuation.resume(throwing: error)
                }
            }
        }
    }

    func expect(_ action: String, _ check: (([String: Any]) -> Bool)? = nil) -> [String: Any] {
        guard messages.count == 1, let msg = messages.first, msg["action"] as? String == action else {
            fail("expected single \(action), got \(messages)")
        }
        if let check, !check(msg) { fail("unexpected \(action) message \(msg)") }
        messages.removeAll()
        return msg
    }

    func expectNothing(_ why: String) {
        guard messages.isEmpty else { fail(why + ": \(messages)") }
    }

    // Wait until the page has posted a resize beyond `count` (WebKit observes sizes between frames).
    func resized(after count: Int, _ why: String) async throws -> Double {
        for _ in 0..<100 {
            if resizes.count > count { return resizes.last! }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        fail("no resize: " + why)
    }

    // A real key press through the window, so WebKit's own radio-group handling runs.
    func press(_ code: UInt16, _ character: Int) async throws {
        let characters = String(UnicodeScalar(character)!)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { fail("no key event") }
            if type == .keyDown { page.keyDown(with: event) } else { page.keyUp(with: event) }
        }
        try await settle()
    }

    func settle() async throws {
        try await Task.sleep(nanoseconds: 150_000_000)     // a few frames: sizes observed, the window resized
    }

    func picture(_ name: String) async throws {
        guard let dir = ProcessInfo.processInfo.environment["CLOVER_SCREENSHOTS"] else { return }
        try await settle()
        let image = try await page.takeSnapshot(configuration: nil)
        guard let data = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) else {
            fail("cannot render snapshot")
        }
        try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    let helpers = #"""
    const check = (ok, why) => { if (!ok) throw Error(why) };
    const visible = el => el.getClientRects().length > 0;
    const elements = sel => [...document.querySelectorAll(sel)].filter(visible);
    const $ = id => document.getElementById(id);
    const style = el => getComputedStyle(el);
    const button = title => {
      const el = elements('button').find(b => b.textContent.trim().toLowerCase() === title ||
        (b.getAttribute('aria-label') || '').toLowerCase() === title);
      check(el, 'missing button ' + title);
      return el;
    };
    const put = (el, value) => {
      el.value = value;
      el.dispatchEvent(new Event('input', {bubbles: true}));
      el.dispatchEvent(new Event('change', {bubbles: true}));
    };
    const work = { activity: 'work', task: 'Draft a project handoff',
      step: 'Summarize the open decisions and assign each one an owner.' };
    const live = extra => renderFocus({preview: false, attachments: [], ...extra});
    const two = [{id: 1, name: 'handoff-draft.png', kind: 'screenshot'}, {id: 2, name: 'decisions.txt', kind: 'upload'}];
    const radio = value => document.querySelector('input[name="activity"][value="' + value + '"]');
    const chosen = () => document.querySelector('input[name="activity"]:checked').value;
    const pick = value => radio(value).click();
    const next = () => $('verify').click();
    const onStep = () => visible($('plan')) === visible($('proof')) ? 'broken' : visible($('plan')) ? 'plan' : 'proof';
    const fresh = () => { renderFocus({preview: true, attachments: []}); live({}); };
    const open = (value, extra) => {
      pick(value);
      if (value === 'work') { put($('task'), work.task); put($('step'), work.step); }
      else if (['read', 'journal', 'learn'].includes(value)) put($('summary'), 'Synthetic ' + value + ' details');
      next();
      check(onStep() === 'proof', 'Continue did not open the evidence for ' + value);
      if (extra) live(extra);
    };
    const clip = {name: 'IMG_4127.MOV', source: 'photos'};
    const header = () => [...document.querySelectorAll('.titlebar button, .titlebar .preview-status')].filter(visible).map(el => el.id);
    const notice = () => $('notice').hidden ? null : {text: $('notice-text').textContent, bg: style($('notice')).backgroundColor,
      color: style($('notice')).color};
    const fit = () => {
      check(document.documentElement.scrollWidth <= innerWidth, 'page horizontal overflow');
      const panel = $('panel').getBoundingClientRect();
      for (const el of elements('#panel *')) {
        const r = el.getBoundingClientRect();
        if (el.closest('.attachment b')) continue;               // a long name ends in an ellipsis on purpose
        check(r.right <= panel.right + 0.5 && r.left >= panel.left - 0.5, 'overflows the panel: ' + (el.id || el.className || el.tagName));
      }
      for (const sel of ['.titlebar', '.tiles', '.footer', '#attachments']) {
        const el = document.querySelector(sel);
        check(el.scrollWidth <= el.clientWidth + 1, sel + ' overflows');
      }
      check($('verify').getBoundingClientRect().bottom <= innerHeight + 1, 'Verify clipped');
    };
    """#

    func exercise() async throws {
        // The page posted a resize right after ready.
        _ = try await resized(after: 0, "after ready")
        guard readyBeforeResize else { fail("no resize after ready") }

        try await js("live({}); await document.fonts.ready;")
        try await settle()
        // Step 1: the measured design.
        try await js(#"""
        const radios = [...document.querySelectorAll('input[name="activity"]')];
        check(radios.map(r => r.value + ':' + r.parentElement.textContent.trim()).join() ===
          'work:Work,meditation:Meditation,art:Art,read:Read,go:Go,journal:Journal,learn:Learn', 'activity choices');
        const group = document.querySelector('[role="radiogroup"]');
        check(radios.every(r => r.type === 'radio' && r.parentElement.tagName === 'LABEL' && group.contains(r)), 'radios in labels in the group');
        check(group.getAttribute('aria-labelledby') === 'plan-heading', 'group labelled by the heading');
        check(chosen() === 'work' && onStep() === 'plan', 'Work first, on step 1');
        check(document.fonts.check('600 16px "DM Sans"'), 'DM Sans unavailable');
        check(!performance.getEntriesByType('resource').some(e => /^https?:/.test(e.name)), 'network resource');
        const brand = document.querySelector('.brand');
        check(brand.textContent.trim() === 'Focus proof', 'brand text');
        check(style(brand).fontSize === '19.5px' && style(brand).fontWeight === '650', 'brand size ' + style(brand).fontSize);
        check(Math.abs(brand.querySelector('svg').getBoundingClientRect().width - 23.4) < 0.1, 'brand icon size');
        const bar = style(document.querySelector('.titlebar'));
        check([bar.paddingTop, bar.paddingRight, bar.paddingBottom, bar.paddingLeft].join(' ') === '18px 32px 6px 32px', 'title bar padding');
        check(document.querySelector('.titlebar').getBoundingClientRect().height === 58, 'title bar height on step 1');
        check(!header().length, 'nothing at the right of step 1: ' + header());
        check($('panel').getBoundingClientRect().width === 520, 'panel width');
        check(style($('panel')).borderRadius === '22px' && style($('panel')).backgroundColor === 'rgb(248, 251, 246)', 'panel look');
        const heading = style($('plan-heading'));
        check($('plan-heading').textContent === 'What are you doing?' && heading.fontSize === '26px' && heading.fontWeight === '650' &&
          heading.letterSpacing === '-0.4px', 'heading');
        const chips = radios.map(r => r.nextElementSibling);
        check(chips.every(c => c.getBoundingClientRect().height === 42 && style(c).fontSize === '15px' &&
          style(c).fontWeight === '600' && style(c).paddingLeft === '16px'), 'chip size');
        check(style(chips[0]).backgroundColor === 'rgb(36, 88, 60)' && style(chips[0]).color === 'rgb(245, 251, 244)', 'selected chip');
        check(style(chips[1]).backgroundColor === 'rgb(255, 255, 255)' &&
          style(chips[1].querySelector('svg')).color === 'rgb(47, 122, 76)', 'other chips');
        check(chips.map(c => c.querySelector('use').getAttribute('href')).join() ===
          '#briefcase,#flower-2,#palette,#book-open,#circle-dot,#notebook-pen,#graduation-cap', 'chip icons');
        check(chips.every(c => document.querySelector(c.querySelector('use').getAttribute('href'))), 'chip symbols exist');
        check($('verify').getBoundingClientRect().height === 56 && $('verify').textContent === 'Continue to evidence', 'primary button');
        check(style($('verify')).backgroundColor === 'rgb(36, 88, 60)', 'button colour');
        check($('task').getBoundingClientRect().height >= 50 && style($('task')).fontSize === '16px', 'controls');
        check($('step').getBoundingClientRect().height === 78, 'textarea starts at 78: ' + $('step').getBoundingClientRect().height);
        check(style($('step')).resize === 'none', 'no resize handle');
        check($('step').placeholder === 'One concrete step, 10 minutes or more' && $('task').placeholder === 'What are you working on?', 'placeholders');
        check(elements('.field label').map(l => l.textContent.trim()).join() === 'Task,Small step', 'short labels');
        check(!elements('.tile').length, 'no evidence on step 1');
        check(!$('hide') && !document.getElementById('eye-off') && !/minimize/i.test(document.body.innerText), 'Minimize is gone');
        check($('notice').hidden, 'no notice when there is nothing to say');
        fit();
        """#)

        // Arrow keys move through the chips.
        window.makeFirstResponder(page)
        try await js("radio('work').focus();")
        try await press(124, NSRightArrowFunctionKey)
        try await js("""
        check(chosen() === 'meditation' && document.activeElement === radio('meditation'), 'right arrow: ' + chosen());
        check($('verify').textContent === 'Continue to recording', 'arrow selection updates the plan');
        // The off-screen page never has focus, so :focus-visible cannot match here; check the rule that draws the ring.
        check([...document.styleSheets[0].cssRules].some(rule => rule.selectorText === '.chip input:focus-visible + span' &&
          rule.style.outlineStyle === 'solid'), 'visible focus ring on the chip');
        """)
        try await press(123, NSLeftArrowFunctionKey)
        try await js("check(chosen() === 'work', 'left arrow: ' + chosen());")
        expectNothing("choosing an activity posts nothing")

        try await js(#"""
        document.activeElement.blur();
        next();
        check(notice() && notice().text === 'Fill this in before continuing.', 'empty field notice ' + JSON.stringify(notice()));
        check(notice().bg === 'rgb(251, 242, 228)', 'local refusal is amber');
        check(document.activeElement === $('task') && $('task').getAttribute('aria-invalid') === 'true', 'empty field focused');
        put($('task'), work.task);
        check($('notice').hidden, 'typing clears the local refusal');
        put($('step'), '   ');
        next();
        check(document.activeElement === $('step') && notice().text === 'Fill this in before continuing.', 'blank step');
        put($('step'), 'x'.repeat(8193));
        next();
        check(notice().text === 'Shorten this answer before continuing.', 'long answer');
        put($('step'), 'a\0b');
        next();
        check(notice().text === 'Remove the invalid character from this answer.', 'NUL');
        check(onStep() === 'plan', 'a refusal stays on step 1');
        put($('step'), work.step);
        $('task').focus();
        $('focus-form').requestSubmit();
        check(onStep() === 'proof', 'Enter continues');
        check(document.activeElement === $('recap-title') && style($('recap-title')).outlineStyle === 'none', 'heading focused without a ring');
        check($('announcement').textContent === 'Evidence step', 'step change announced');
        """#)
        expectNothing("Continue posted something else")
        guard plannedCount == 1 else { fail("only a valid Continue posts planned, once: \(plannedCount)") }
        try await js("check(!$('back').disabled && elements('.tile').every(t => !t.disabled), 'planned locks nothing');")

        // Step 2: the recap, the divider, the four tiles.
        try await js(#"""
        live({});
        check(onStep() === 'proof', 'a render keeps the step');
        check($('recap-title').textContent === work.task && $('recap-title').title === work.task, 'recap title');
        check($('recap-line').textContent === work.step && $('recap-line').title === work.step, 'recap line');
        check(style($('recap-line')).color === 'rgb(63, 90, 72)' && style($('recap-line')).fontSize === '15px', 'supporting text');
        const recap = style(document.querySelector('.recap'));
        check(recap.borderBottomColor === 'rgb(214, 226, 213)' && recap.paddingBottom === '20px', 'divider');
        check($('evidence-label').textContent === 'Show 10 minutes of it', 'evidence label');
        check(elements('.tile').length === 4 && elements('.tile').every(t => t.getBoundingClientRect().height === 84), 'four 84px tiles');
        check(elements('.tile').map(t => t.textContent.trim()).join() === 'Screenshot,Camera,Record screen,Upload', 'tile labels');
        check(elements('.tile use').map(u => u.getAttribute('href')).join() === '#screenshot,#camera,#monitor-record,#upload', 'tile icons');
        check(elements('.tile').every(t => t.scrollWidth <= t.clientWidth && t.lastChild.nodeType === 3 && getComputedStyle(t).lineHeight !== 'normal' && (() => { const r = document.createRange(); r.selectNodeContents(t); return [...r.getClientRects()].filter(b => b.height < 24 && b.width > 24).length === 1; })()), 'one-line tile labels');
        check(elements('.tile svg').every(svg => Math.round(svg.getBoundingClientRect().width) === 20), '20px tile icons');
        check(Math.round(elements('.tile')[0].getBoundingClientRect().width) === 108, 'four columns at 520: ' + elements('.tile')[0].getBoundingClientRect().width);
        check($('verify').textContent === 'Verify with Codex' && $('verify').getBoundingClientRect().height === 56, 'Verify');
        check(document.querySelector('.titlebar').getBoundingClientRect().height === 58, 'title bar height on step 2');
        check(header().join() === 'back', 'only Back at the right of step 2: ' + header());
        const back = $('back');
        check(back.textContent.trim() === 'Back' && back.querySelector('use').getAttribute('href') === '#arrow-left', 'Back label and icon');
        check(back.getBoundingClientRect().height === 34 && style(back).fontSize === '14px' && style(back).fontWeight === '600', 'Back look');
        fit();
        next();
        check(notice() && notice().text === 'Add evidence first.', 'no attachment notice');
        check(document.activeElement === elements('.tile')[0], 'no attachment focuses the first tile');
        """#)
        expectNothing("a local refusal posted")

        // Back keeps the answers and attachments, and posts nothing.
        try await js(#"""
        live({attachments: two});
        $('back').click();
        check(onStep() === 'plan' && document.activeElement === radio('work'), 'Back returns to the selected chip');
        check($('task').value === work.task && $('step').value === work.step, 'answers kept');
        check($('notice').hidden && $('announcement').textContent === 'Plan step', 'Back clears the refusal and is announced');
        next();
        check(elements('.attachment').length === 2, 'attachments kept');
        """#)
        expectNothing("Back posted")

        // One press of Verify, with exactly the applicable answers.
        try await js("next(); next();")
        let verify = expect("verify") { $0.count == 2 }
        guard verify["answers"] as? [String: String] == ["activity": "work", "task": "Draft a project handoff",
                                                          "step": "Summarize the open decisions and assign each one an owner."]
        else { fail("work answers \(verify)") }

        // Every other activity: its step 1, its recap, and what Verify sends.
        let plans: [(String, String, String, String, String)] = [
            ("read", "Read", "What content or plot did you cover?", "", "Show 10 minutes of it"),
            ("journal", "Journal", "What did you journal about?", "", "Show 10 minutes of it"),
            ("learn", "Learn", "What did you learn?", "", "Show 10 minutes of it"),
            ("art", "Art", "", "Show evidence of what you made.", "Evidence"),
            ("go", "Go", "", "Show evidence of a game or practice.", "Evidence"),
        ]
        for (activity, name, question, blurb, label) in plans {
            let summary = !question.isEmpty
            let detail = "Synthetic \(activity) details"
            try await js("""
            fresh();
            pick('\(activity)');
            check(!elements('input[type="text"]').length && elements('textarea').length === \(summary ? 1 : 0), 'wrong fields for \(activity)');
            if (\(summary)) {
              check($('summary-label').textContent === '\(question)' && $('summary').placeholder.length > 0, 'summary question for \(activity)');
              next();
              check(notice().text === 'Fill this in before continuing.' && document.activeElement === $('summary'), 'empty summary');
            }
            check(visible($('activity-text')) === \(!blurb.isEmpty) && $('activity-text').textContent === '\(blurb)', 'text for \(activity)');
            check($('verify').textContent === 'Continue to evidence', 'button for \(activity)');
            fit();
            open('\(activity)', {attachments: two.slice(0, 1)});
            check($('recap-title').textContent === '\(name)', 'recap title for \(activity)');
            check(visible($('recap-line')) === \(summary) && $('recap-line').textContent === '\(summary ? detail : "")', 'recap line for \(activity)');
            check($('evidence-label').textContent === '\(label)', 'evidence label for \(activity)');
            check(elements('.tile').length === 4 && $('verify').textContent === 'Verify with Codex', 'evidence for \(activity)');
            fit();
            next();
            """)
            let msg = expect("verify") { $0.count == 2 }
            var expected = ["activity": activity]
            if summary { expected["summary"] = detail }
            guard msg["answers"] as? [String: String] == expected else { fail("unexpected answers for \(activity): \(msg)") }
        }

        // Drafts stay with their activity, and a long recap is clamped with its full text in the title.
        try await js(#"""
        fresh();
        put($('task'), 'Kept task');
        pick('read'); put($('summary'), 'Kept summary');
        pick('work'); check($('task').value === 'Kept task', 'work draft');
        pick('read'); check($('summary').value === 'Kept summary', 'read draft');
        pick('work');
        const long = 'A very long task that keeps going '.repeat(20).trim();
        put($('task'), long); put($('step'), long);
        next();
        const title = $('recap-title'), line = $('recap-line');
        check(title.getBoundingClientRect().height <= 2 * 26 * 1.2 + 1 && title.scrollHeight > title.clientHeight, 'title clamps to 2 lines');
        check(line.getBoundingClientRect().height <= 3 * 15 * 1.5 + 1 && line.scrollHeight > line.clientHeight, 'line clamps to 3 lines');
        check(title.title === long && line.title === long, 'full text in title');
        fit();
        """#)

        // Busy: everything locks, Back included; notices show on both steps.
        try await js(#"""
        fresh();
        open('work', {attachments: two, busy: 'verify'});
        check(notice().text === 'Codex is checking…' && notice().bg === 'rgb(232, 242, 230)', 'working notice is green');
        check($('verify').disabled && style($('verify')).opacity === '0.55', 'Verify disabled while busy');
        check($('back').disabled, 'Back locked while busy');
        check([...document.querySelectorAll('input, textarea')].every(el => el.disabled), 'fields locked while busy');
        check(elements('.tile').every(t => t.disabled), 'tiles locked while busy');
        check(elements('[data-remove]').every(b => b.disabled), 'Remove locked while busy');
        $('back').click();
        check(onStep() === 'proof', 'a locked Back does nothing');
        live({attachments: two});
        check(!$('back').disabled && !$('verify').disabled && elements('.tile').every(t => !t.disabled), 'unlocked again');
        live({busy: 'verify'});
        $('back').disabled = false; $('back').click();
        check(onStep() === 'plan' && notice().text === 'Codex is checking…', 'notices show on step 1 too');
        check(radio('work').disabled && $('task').disabled && $('verify').disabled, 'step 1 locked while busy');
        live({});
        check(!radio('work').disabled && !$('task').disabled && $('task').value === work.task, 'fields editable again, draft kept');
        """#)
        expectNothing("notices and Back post nothing")

        // A change of activity puts the feedback away; a different text, or feedback after an operation, shows again.
        try await js(#"""
        live({feedback: 'Revise these details.', rejected: true});
        check(notice().text === 'Revise these details.' && notice().bg === 'rgb(251, 242, 228)', 'rejection on step 1');
        pick('art');
        check($('notice').hidden, 'another activity dismisses it');
        live({feedback: 'Revise these details.', rejected: true});
        check($('notice').hidden, 'the same feedback stays away');
        live({feedback: 'Something else.', rejected: true});
        check(notice().text === 'Something else.', 'different feedback shows');
        pick('go');
        live({busy: 'verify'});
        live({feedback: 'Something else.', rejected: true});
        check(notice().text === 'Something else.', 'feedback after an operation shows again');
        next();
        check(notice().text === 'Something else.', 'and stays on step 2');
        """#)
        // A release retry has no busy step between its two identical messages.
        try await js(#"""
        fresh();
        open('meditation', {recording: clip, feedback: 'Proof accepted.', rejected: true});
        $('back').click(); pick('art'); pick('meditation'); next();
        check($('notice').hidden, 'dismissed');
        next();
        live({recording: clip, feedback: 'Proof accepted.', rejected: true});
        check(notice().text === 'Proof accepted.', 'the answer to Verify shows again');
        """#)
        _ = expect("verifyRecording")

        // Tiles post capture; each Remove posts its id.
        try await js("fresh(); open('work', {attachments: two});")
        for (title, kind) in [("screenshot", "screenshot"), ("camera", "photo"), ("record screen", "record"), ("upload", "upload")] {
            try await js("live({attachments: two}); button('\(title)').click();")
            _ = expect("capture") { $0.count == 2 && $0["kind"] as? String == kind }
        }
        for id in [1, 2] {
            try await js("live({attachments: two}); elements('[data-remove]')[\(id - 1)].click();")
            _ = expect("remove") { $0.count == 2 && ($0["id"] as? NSNumber)?.intValue == id }
        }

        // Attachments grow the page; a rejection takes the amber style.
        try await js("live({});")
        try await settle()
        var count = resizes.count
        let before = resizes.last ?? 0
        try await js(#"""
        live({attachments: two, feedback: 'The screenshot shows an empty document. Add the finished summary.', rejected: true});
        const rows = elements('.attachment');
        check(rows.length === 2, 'two attachment rows');
        check(rows[0].querySelector('b').textContent === 'handoff-draft.png' && rows[1].textContent.includes('decisions.txt'), 'names');
        check(rows[0].querySelector('use').getAttribute('href') === '#image' && rows[1].querySelector('use').getAttribute('href') === '#document', 'row icons');
        check(rows.every(r => r.querySelector('button').textContent === 'Remove'), 'Remove buttons');
        check(style(rows[0].querySelector('b')).fontWeight === '650', 'bold names');
        check(notice().bg === 'rgb(251, 242, 228)' && notice().color === 'rgb(94, 65, 22)', 'rejection is amber');
        """#)
        let grown = try await resized(after: count, "attachments added")
        guard grown > before + 40 else { fail("attachments did not grow the page: \(before) -> \(grown)") }
        try await settle()
        try await js("""
        fit();
        check($('notice').getBoundingClientRect().bottom <= $('verify').getBoundingClientRect().top, 'notice above the button');
        """)

        // Dynamic labels are numbered per file type and retain original names for tooltips.
        try await js(#"""
        const numbered = [
          {id: 11, name: 'screenshot1', fileType: 'screenshot', sourceName: 'Screen one.png', kind: 'screenshot'},
          {id: 12, name: 'video', fileType: 'video', sourceName: 'Screen recording.mov', kind: 'record'},
          {id: 13, name: 'screenshot2', fileType: 'screenshot', sourceName: 'Screen two.png', kind: 'screenshot'},
        ];
        live({attachments: numbered});
        check(elements('.attachment b').map(b => b.textContent).join() === 'screenshot1,video,screenshot2', 'per-type labels');
        check(elements('.attachment b').map(b => b.title).join() === 'Screen one.png,Screen recording.mov,Screen two.png', 'original names remain available as tooltips');
        check(elements('.attachment button').map(b => b.getAttribute('aria-label')).join() === 'Remove screenshot1,Remove video,Remove screenshot2', 'remove labels use current names');
        check(elements('.attachment use').map(u => u.getAttribute('href')).join() === '#image,#film,#image', 'file-type icons are independent of display names');
        live({attachments: [
          {id: 12, name: 'video', fileType: 'video', sourceName: 'Screen recording.mov', kind: 'record'},
          {id: 13, name: 'screenshot', fileType: 'screenshot', sourceName: 'Screen two.png', kind: 'screenshot'},
        ]});
        check(elements('.attachment b').map(b => b.textContent).join() === 'video,screenshot', 'removal rerender drops an unnecessary number');
        """#)

        // A growing textarea grows the page, up to 160 px, then scrolls.
        try await js("fresh();")
        try await settle()
        count = resizes.count
        try await js(#"""
        put($('step'), 'A longer step.\n'.repeat(4));
        check($('step').getBoundingClientRect().height > 78, 'textarea grows');
        """#)
        _ = try await resized(after: count, "textarea grew")
        try await js(#"""
        put($('step'), 'Line\n'.repeat(30));
        check($('step').getBoundingClientRect().height === 160 && style($('step')).overflowY === 'auto', 'textarea caps at 160');
        renderFocus({preview: true, attachments: []});
        check($('step').getBoundingClientRect().height === 78, 'a new session starts with a small textarea');
        """#)

        // Five attachments disable the tiles.
        try await js(#"""
        fresh();
        open('work');
        const five = [1, 2, 3, 4, 5].map(id => ({id, name: 'proof-' + id + '.png', kind: 'photo'}));
        live({attachments: five});
        check(elements('.tile').every(t => t.disabled && t.title === 'Remove an attachment to add another.'), 'five disable the tiles');
        check(elements('[data-remove]').every(b => !b.disabled), 'Remove stays available at five');
        live({attachments: five.slice(0, 4)});
        check(elements('.tile').every(t => !t.disabled && !t.title), 'four leave the tiles on');
        """#)

        // Capture notices; the screen recording's Stop lives in the record timer, so the page has no Finish or Cancel.
        try await js(#"""
        live({attachments: two, busy: 'photo'});
        check(notice().text === 'Waiting for the camera…', 'camera notice');
        live({attachments: [...two, {id: 3, name: 'Screen recording.mov', kind: 'record'}], busy: 'record'});
        check(notice().text === 'Recording screen…', 'recording notice');
        check(!elements('.notice button').length, 'no buttons in the recording notice');
        check(!elements('button').some(b => /finish|cancel/i.test(b.textContent)), 'no Finish or Cancel buttons');
        check(!document.querySelector('#finish, #cancel, .capture-actions'), 'no Finish or Cancel markup');
        check(elements('.attachment')[2].querySelector('use').getAttribute('href') === '#film', 'film icon for a recording');
        live({attachments: two, busy: 'record', finishing: true});
        check(notice().text === 'Preparing the recording…', 'finishing notice');
        check(notice().bg === 'rgb(232, 242, 230)', 'finishing is a working notice');
        const media = [{id: 1, name: 'Camera video.mov', kind: 'photo'}, {id: 2, name: 'Photo.png', kind: 'photo'},
          {id: 3, name: 'clip.MP4', kind: 'upload'}, {id: 4, name: 'notes.txt', kind: 'upload'}, {id: 5, name: 'Screenshot.png', kind: 'screenshot'}];
        live({attachments: media});
        check(elements('.attachment use').map(u => u.getAttribute('href')).join() === '#film,#image,#film,#document,#image',
          'icons by kind and extension');
        """#)
        expectNothing("the page posts nothing for notices")

        // Meditation: two large tiles, the chosen recording, and Verify recording.
        try await js(#"""
        fresh();
        pick('meditation');
        check($('activity-text').textContent === 'Meditate for 5 minutes with your eyes closed, and record it on your phone or camera.', 'meditation text');
        check(!elements('textarea, input[type="text"]').length && $('verify').textContent === 'Continue to recording', 'meditation plan');
        fit();
        next();
        live({attachments: two});
        check($('recap-title').textContent === '5 minutes of meditation', 'meditation title');
        check($('recap-line').textContent === 'Eyes closed for at least 97% of it. Checked on this Mac, never uploaded.', 'meditation line');
        check(elements('.label').map(l => l.textContent).join() === 'Add today’s recording', 'only the recording label');
        const tiles = elements('.tile');
        check(tiles.map(t => t.textContent.trim()).join() === 'Choose from Photos,Choose a file', 'recording tiles');
        check(tiles.every(t => t.getBoundingClientRect().height === 84 && style(t).fontSize === '14px' &&
          Math.round(t.querySelector('svg').getBoundingClientRect().width) === 20), 'the same tiles as evidence');
        check(tiles[0].getBoundingClientRect().top === tiles[1].getBoundingClientRect().top, 'side by side');
        check(tiles.map(t => t.querySelector('use').getAttribute('href')).join() === '#images,#folder-open', 'recording icons');
        check(!elements('.attachment').length && !visible($('check')), 'no attachments, recording or check yet');
        check($('verify').textContent === 'Verify recording', 'Verify recording');
        next();
        check(notice().text === 'Add evidence first.' && document.activeElement === tiles[0], 'no recording refused');
        fit();
        """#)
        expectNothing("meditation refusals posted")
        for (title, source) in [("choose from photos", "photos"), ("choose a file", "file")] {
            try await js("live({}); button('\(title)').click();")
            _ = expect("chooseRecording") { $0.count == 2 && $0["source"] as? String == source }
        }
        try await js(#"""
        live({busy: 'photos'});
        check(notice().text === 'Waiting for Photos…' && $('back').disabled && elements('.tile').every(t => t.disabled), 'Photos busy');
        live({busy: 'file'});
        check(notice().text === 'Waiting for a file…', 'file busy');
        live({recording: {name: 'sit.mov', source: 'file'}});
        check($('recording-source').textContent === 'From a file', 'file source');
        live({recording: clip});
        const row = $('recording');
        check(visible(row) && $('recording-name').textContent === 'IMG_4127.MOV' && $('recording-name').title === 'IMG_4127.MOV', 'recording name');
        check($('recording-source').textContent === 'From Photos' && row.querySelector('use').getAttribute('href') === '#film', 'recording source and icon');
        check(Math.abs($('recording-remove').getBoundingClientRect().right - row.getBoundingClientRect().right) < 1, 'Remove at the right');
        fit();
        $('recording-remove').click();
        """#)
        _ = expect("removeRecording") { $0.count == 1 }
        try await js("live({recording: clip}); next(); next();")
        _ = expect("verifyRecording") { $0.count == 1 }

        // The check card, first-time setup, and Cancel.
        try await js(#"""
        live({recording: clip, busy: 'check', progress: 0.42});
        check(!visible($('recording-choose')) && !elements('.tile').length, 'label and tiles give way to the check');
        check(visible($('check')) && $('check-text').textContent === 'Checking on this Mac' && $('check-percent').textContent === '42%', 'check card');
        check(style($('check')).backgroundColor === 'rgb(255, 255, 255)' && style($('check')).paddingTop === '16px', 'card look');
        const bar = $('check-bar');
        check(bar.getAttribute('role') === 'progressbar' && bar.getAttribute('aria-valuenow') === '42', 'progressbar');
        check(bar.getBoundingClientRect().height === 8, 'bar height');
        check(Math.abs($('check-fill').getBoundingClientRect().width / bar.getBoundingClientRect().width - 0.42) < 0.005, 'fill width');
        check(visible($('recording')) && $('recording-remove').disabled && $('back').disabled, 'row stays, Remove and Back locked');
        const cancel = $('verify');
        check(cancel.textContent === 'Cancel check' && !cancel.disabled && style(cancel).backgroundColor === 'rgb(255, 255, 255)' &&
          style(cancel).color === 'rgb(36, 88, 60)' && style(cancel).borderTopWidth === '1px', 'outlined Cancel check');
        check($('notice').hidden && $('announcement').textContent === 'Checking on this Mac', 'announced once, no notice');
        fit();
        next(); next();
        """#)
        _ = expect("cancelCheck") { $0.count == 1 }
        try await js(#"""
        live({recording: clip, busy: 'setup'});
        check($('check-text').textContent === 'Preparing the eye check. This happens once and needs the internet.', 'setup text');
        check($('check-percent').textContent === '' && !visible($('check-bar')), 'setup has no percentage or bar');
        check($('verify').textContent === 'Cancel check', 'setup can be cancelled');
        live({recording: clip, busy: 'setup', feedback: 'Input lock is unavailable.', rejected: true});
        check(notice().text === 'Input lock is unavailable.' && notice().bg === 'rgb(251, 242, 228)', 'lockdown notice during the check');
        next();
        """#)
        _ = expect("cancelCheck") { $0.count == 1 }
        try await js(#"""
        live({recording: clip, feedback: 'Not yet.\n\nEyes were open.', rejected: true});
        check(visible($('recording-choose')) && !visible($('check')) && $('verify').textContent === 'Verify recording' &&
          !$('verify').classList.contains('cancel'), 'back to choosing');
        check(notice().text === 'Not yet.\n\nEyes were open.', 'failure keeps its lines');
        $('back').click();
        check(chosen() === 'meditation' && $('verify').textContent === 'Continue to recording', 'Back to the meditation plan');
        pick('art'); next();
        check(elements('.tile').length === 4 && !visible($('recording')), 'the recording stays with meditation');
        $('back').click(); pick('meditation'); next();
        check($('recording-name').textContent === 'IMG_4127.MOV', 'the recording survived Back');
        """#)
        expectNothing("Back and activity changes post nothing")

        // Markup in names, answers and feedback is shown as text; direction overrides are stripped.
        try await js(#"""
        const evil = '<img src=x onerror=alert(1)>';
        live({recording: {name: evil + '\u202Evom.exe' + 'a'.repeat(160), source: '<b>'}});
        check($('recording-name').textContent.startsWith(evil) && !$('recording-name').textContent.includes('\u202E'), 'recording name as text');
        check($('recording-source').textContent === '', 'unknown source ignored');
        fit();
        fresh();
        pick('work'); put($('task'), evil); put($('step'), evil); next();
        check($('recap-title').textContent === evil, 'recap as text');
        live({attachments: [{id: 7, name: evil + '\u202Egnp.exe' + 'a'.repeat(160), kind: 'upload'}],
              feedback: '<script>unsafe()</script> ' + evil, rejected: true});
        check(!document.querySelector('img[src=x]') && !document.querySelector('#notice script'), 'markup was parsed');
        const name = elements('.attachment b')[0].textContent;
        check(name.startsWith(evil) && !name.includes('\u202E'), 'name shown as text without overrides');
        check(notice().text.includes('<script>unsafe()</script>'), 'feedback shown as text');
        fit();
        """#)

        // The preview: Preview and its close button, after Back; a success returns to an empty step 1.
        let plannedBeforePreview = plannedCount
        try await js(#"""
        renderFocus({preview: true, attachments: [], feedback: 'Preview · nothing is blocked or saved.'});
        check(onStep() === 'plan' && chosen() === 'work' && $('task').value === '', 'a new session starts at step 1');
        check(header().join() === 'preview,close' && $('preview').textContent.trim().startsWith('Preview'), 'preview title bar');
        check(document.querySelector('.titlebar').getBoundingClientRect().height === 58, 'preview title bar height');
        const close = $('close');
        check(close.getAttribute('aria-label') === 'Close preview' && close.getBoundingClientRect().width === 34 &&
          close.getBoundingClientRect().height === 34, 'close button');
        check(notice().bg === 'rgb(232, 242, 230)', 'neutral preview message is green');
        open('work');
        check(header().join() === 'back,preview,close', 'Back then Preview: ' + header());
        check($('preview').getBoundingClientRect().left > $('back').getBoundingClientRect().right, 'Preview at the far right');
        check(document.querySelector('.titlebar').getBoundingClientRect().height === 58, 'preview step 2 title bar height');
        fit();
        """#)
        guard plannedCount == plannedBeforePreview else { fail("a preview posted planned") }
        try await picture("preview")
        try await js(#"""
        renderFocus({preview: true, attachments: [], verified: true, feedback: 'Preview · Looks complete.'});
        check(onStep() === 'plan' && chosen() === 'work', 'a preview success returns to step 1');
        check(notice().bg === 'rgb(232, 242, 230)', 'preview success is green');
        check($('task').value === '' && $('step').value === '', 'a preview success clears the drafts');
        $('close').click();
        """#)
        _ = expect("closePreview") { $0.count == 1 }
        try await js(#"""
        renderFocus({preview: true, attachments: []});
        $('task').focus();
        document.activeElement.dispatchEvent(new KeyboardEvent('keydown', {key: 'Escape', bubbles: true}));
        """#)
        _ = expect("closePreview")

        // Command-Q, W, M and H hide a live window or close a preview, on both steps.
        for key in ["q", "w", "m", "h", "Q"] {
            for preview in [false, true] {
                for second in [false, true] {
                    try await js("""
                    fresh();
                    renderFocus({preview: \(preview), attachments: []});
                    if (\(second)) open('art');
                    const event = new KeyboardEvent('keydown', {key: '\(key)', metaKey: true, bubbles: true, cancelable: true});
                    document.activeElement.dispatchEvent(event);
                    check(event.defaultPrevented, 'Command-\(key) never reaches the Hammerspoon menu');
                    """)
                    _ = expect(preview ? "closePreview" : "hide") { $0.count == 1 }
                }
            }
        }
        try await js(#"""
        live({attachments: []});
        check(!radio('work').disabled && !$('verify').disabled, 'hiding never locks the form');
        for (const key of ['q', 'w', 'm', 'h']) {
          for (const modifiers of [{}, {metaKey: true, shiftKey: true}, {metaKey: true, ctrlKey: true}, {metaKey: true, altKey: true}]) {
            const event = new KeyboardEvent('keydown', {key, bubbles: true, cancelable: true, ...modifiers});
            document.activeElement.dispatchEvent(event);
            check(!event.defaultPrevented, 'only plain Command closes');
          }
        }
        """#)
        expectNothing("plain keys and other modifiers did nothing")

        // Command-V on the evidence step attaches what was copied.
        try await js(#"""
        window.paste = (extra = {}) => {
          const event = new KeyboardEvent('keydown', {key: 'v', metaKey: true, bubbles: true, cancelable: true, ...extra});
          document.activeElement.dispatchEvent(event);
          return event.defaultPrevented;
        };
        fresh();
        check(!paste(), 'step 1 keeps text pasting');
        open('art');
        check(paste(), 'Command-V is taken on step 2');
        check(paste({repeat: true}), 'a held Command-V is swallowed');
        """#)
        _ = expect("capture") { $0.count == 2 && $0["kind"] as? String == "paste" }
        try await js(#"""
        live({busy: 'paste'});
        check(notice().text === 'Adding what you copied…', 'paste notice');
        paste();
        live({});
        check(!paste({shiftKey: true}), 'Command-Shift-V is left alone');
        live({attachments: [1, 2, 3, 4, 5].map(id => ({id, name: 'proof-' + id + '.png', kind: 'paste'}))});
        paste();
        check(notice().text === 'Remove an attachment to add another.', 'full');
        fresh();
        open('meditation');
        check(!paste(), 'meditation ignores Command-V');
        """#)
        expectNothing("a repeat, busy, full, shifted or meditation Command-V posted")

        // Pictures, with the design's own words.
        let sample = """
        fresh();
        put($('task'), 'Hackathon Club: January meeting plan');
        put($('step'), 'Pick two hackathons to enter and write down each deadline and team size');
        """
        try await js(sample + "document.activeElement.blur();")
        try await picture("plan-work")
        try await js("""
        next();
        live({attachments: [{id: 1, name: 'meeting-plan.png', kind: 'screenshot'}, {id: 2, name: 'screen-recording.mov', kind: 'record'}]});
        document.activeElement.blur();
        """)
        try await picture("proof-work")
        try await js("fresh(); pick('meditation'); document.activeElement.blur();")
        try await picture("plan-meditation")
        try await js("next(); live({recording: clip}); document.activeElement.blur();")
        try await picture("proof-meditation")
        try await js("live({recording: clip, busy: 'check', progress: 0.42});")
        try await picture("checking")
        try await js("live({recording: clip, busy: 'setup'});")
        try await picture("setup")

        // Narrow windows: two columns of tiles and 20 px sides.
        follow = false
        window.setContentSize(NSSize(width: 400, height: 900))
        try await settle()
        try await js(#"""
        fresh();
        check(style(document.querySelector('.titlebar')).paddingLeft === '20px', 'narrow side padding');
        fit();
        open('work', {attachments: two});
        check(style(document.querySelector('.tiles')).gridTemplateColumns.split(' ').length === 2, 'two tile columns when narrow');
        fit();
        fresh();
        open('meditation', {recording: {name: 'a-very-long-recording-name-'.repeat(6) + '.mov', source: 'photos'}});
        fit();
        live({recording: clip, busy: 'setup'});
        fit();
        """#)
        // A page taller than the window: the panel is capped and only the body scrolls.
        window.setContentSize(NSSize(width: 520, height: 360))
        try await settle()
        for (opening, extra) in [("", "{}"), ("open('work');", "{attachments: two}"),
                                 ("open('meditation');", "{recording: clip, feedback: 'Not yet.', rejected: true}")] {
            try await js("""
            fresh(); \(opening) live(\(extra));
            const body = $('focus-form');
            check($('panel').getBoundingClientRect().height <= innerHeight + 0.5, 'panel capped at the window');
            check(body.scrollHeight > body.clientHeight && style(body).overflowY === 'auto', 'body scrolls');
            check(visible($('verify')) && $('verify').getBoundingClientRect().bottom <= innerHeight + 1, 'footer stays in view');
            fit();
            """)
        }
        expectNothing("layout checks posted")
        print("PASS  WebKit two-step panel: activities, continue, recap, Back, verify, captures, recording, eye check, notices, preview, keys, layout")
        exit(0)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
try MainActor.assumeIsolated {
    try CloverTest().start()
}
DispatchQueue.main.asyncAfter(deadline: .now() + 40) { fail("WebKit round trip timed out") }
app.run()

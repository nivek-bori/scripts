-- Self-tests to run from the Hammerspoon Console: focus.test() and focus.testLive(delay).
-- Not run by run_tests.sh; it reads the real Dia, so it only makes sense inside Hammerspoon.
return function(focus)
  local distractions = focus.distractions
  local M = {}

  function M.test()
    local pass, fail = 0, 0
    local function expect(name, got, want)
      if got == want then
        pass = pass + 1
        print("PASS  " .. name)
      else
        fail = fail + 1
        print(string.format("FAIL  %s: got %s, want %s", name, hs.inspect(got), hs.inspect(want)))
      end
    end

    print("-- URL parsing --")
    expect("plain domain",   distractions.hostOf("https://github.com/org/repo"), "github.com")
    expect("subdomain",      distractions.hostOf("https://gist.github.com/x"), "gist.github.com")
    expect("port stripped",  distractions.hostOf("http://localhost:3000/a"), "localhost")
    expect("query stripped", distractions.hostOf("https://figma.com?x=1"), "figma.com")
    expect("about: page",    distractions.hostOf("about:blank"), nil)
    expect("empty string",   distractions.hostOf(""), nil)
    expect("AppleScript quoting", distractions.asString('a"b\\c'), '"a\\"b\\\\c"')

    print("-- Domain matching --")
    expect("exact",        distractions.matches("github.com", "github.com"), true)
    expect("subdomain",    distractions.matches("gist.github.com", "github.com"), true)
    expect("lookalike",    distractions.matches("notgithub.com", "github.com"), false)
    expect("suffix trick", distractions.matches("github.com.evil.com", "github.com"), false)

    print("-- Rules --")
    for _, r in ipairs(distractions.rules) do
      expect("rule found: " .. r.domain, distractions.findRule(r.domain), r)
    end

    print("-- Dia connection --")
    local ok, url, raw = distractions.readDia()
    expect("AppleScript ran", ok, true)
    if ok then print("      focused tab URL: " .. hs.inspect(url))
    else print("      error: " .. hs.inspect(raw)) end

    print("-- Timer --")
    expect("the rule detector timer is running", focus.engine.pollTimer:running(), true)

    print(string.format("== %d passed, %d failed ==", pass, fail))
  end

  function M.testLive(delay)
    delay = delay or 5
    print(string.format("Switch to Dia now. Checking in %d seconds...", delay))
    M.liveTimer = hs.timer.doAfter(delay, function()
      local app = hs.application.frontmostApplication()
      local name = app and app:name()
      print("front app: " .. hs.inspect(name) .. (name == "Dia" and "  PASS" or "  FAIL, expected \"Dia\""))
      local ok, url, raw = distractions.readDia()
      print("URL:  " .. (ok and hs.inspect(url) or ("error " .. hs.inspect(raw))))
      local host = distractions.hostOf(url)
      print("host: " .. hs.inspect(host))
      local r = host and distractions.findRule(host)
      print("rule: " .. (r and r.domain or "none"))
    end)
  end

  return M
end

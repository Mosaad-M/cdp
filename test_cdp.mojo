# ============================================================================
# test_cdp.mojo — CDP Module Tests
# ============================================================================
#
# Tests require Chrome/Chromium installed. Tests that need a browser are
# skipped if Chrome is unavailable.
# ============================================================================

from cdp import Browser, Page, chrome_available, _spawn_silent
from json import parse_json
from std.time import monotonic, sleep


# ============================================================================
# Test helpers
# ============================================================================


def assert_true(cond: Bool, label: String) raises:
    if not cond:
        raise Error(label + ": expected True, got False")


def assert_eq(actual: String, expected: String, label: String) raises:
    if actual != expected:
        raise Error(label + ": expected '" + expected + "', got '" + actual + "'")


# ============================================================================
# Unit tests (no browser needed)
# ============================================================================


def test_browser_init() raises:
    """Browser initializes with default values."""
    var b = Browser()
    assert_true(b.port == 9222, "default port")
    assert_true(not b._launched, "not launched")


def test_page_init() raises:
    """Page initializes with default values."""
    var p = Page()
    assert_true(not p._connected, "not connected")
    assert_true(p._msg_id == 0, "msg_id starts at 0")


def test_spawn_silent() raises:
    """The child gets stdin/stdout/stderr on /dev/null and its arguments arrive
    unmodified (no shell quoting). Needs no Chrome: it spawns /bin/sh."""
    var out = "/tmp/cdp_spawn_silent_" + String(monotonic()) + ".out"
    var script = (
        # MARK lines must never reach this test's terminal
        "echo CDP_MARKER_STDOUT; echo CDP_MARKER_STDERR >&2; "
        'if [ /dev/stdin -ef /dev/null ] && [ /dev/stdout -ef /dev/null ] '
        '&& [ /dev/stderr -ef /dev/null ]; then s=null; else s=other; fi; '
        'printf "%s|%s" "$s" "$1" > "$2"'
    )
    var weird = "a b'c\"d $HOME `x` ;&|"
    _ = _spawn_silent("/bin/sh", ["-c", script, "name", weird, out])
    var got = String("")
    for _ in range(100):
        try:
            got = open(out, "r").read()
        except:
            got = ""
        if got.byte_length() > 0:
            break
        sleep(0.05)
    assert_eq(got, "null|" + weird, "stdio on /dev/null, argument intact")


# ============================================================================
# Integration tests (require Chrome)
# ============================================================================


def test_browser_launch_and_targets() raises:
    """Launch Chrome, get targets, close."""
    var browser = Browser.launch()

    var targets = browser.get_targets()
    assert_true(targets.kind == 4, "targets is array")  # JSON_ARRAY

    browser.close()


def test_navigate_and_evaluate() raises:
    """Navigate to a page and evaluate JavaScript."""
    var browser = Browser.launch()
    var targets = browser.get_targets()

    # Get first page target's WebSocket URL
    var ws_url = String("")
    if targets.kind == 4:  # JSON_ARRAY
        for i in range(len(targets)):
            var target = targets.get(i)
            if target.has_key("type"):
                var target_type = target.get_string("type")
                if target_type == "page":
                    ws_url = target.get_string("webSocketDebuggerUrl")
                    break

    if ws_url.byte_length() == 0:
        browser.close()
        raise Error("no page target found")

    var page = Page.connect_to_target(ws_url)

    # Navigate to a data URI (no network needed)
    page.navigate(
        "data:text/html,<html><head><title>Test</title></head>"
        "<body><h1>Hello CDP</h1></body></html>"
    )
    page.wait_for_load()

    # Evaluate JavaScript
    var title = page.evaluate("document.title")
    assert_eq(title, "Test", "page title")

    var h1 = page.query_selector_text("h1")
    assert_eq(h1, "Hello CDP", "h1 text")

    page.close()
    browser.close()


def test_click_and_type() raises:
    """Click a button and type into an input."""
    var browser = Browser.launch()
    var page = browser.new_page()

    page.navigate(
        "data:text/html,<html><body>"
        "<input id='inp' value=''>"
        "<button id='btn' onclick=\"document.getElementById('inp').value='clicked'\">Go</button>"
        "</body></html>"
    )
    page.wait_for_load()

    # Type into the input
    page.type_text("#inp", "hello world")
    var val = page.evaluate("document.getElementById('inp').value")
    assert_eq(val, "hello world", "type_text value")

    # Click the button (overwrites value)
    page.click("#btn")
    var after_click = page.evaluate("document.getElementById('inp').value")
    assert_eq(after_click, "clicked", "click sets value")

    page.close()
    browser.close()


def test_wait_for_selector() raises:
    """Wait_for_selector finds an element and raises on timeout."""
    var browser = Browser.launch()
    var page = browser.new_page()

    page.navigate(
        "data:text/html,<html><body><p id='target'>Found</p></body></html>"
    )
    page.wait_for_load()

    # Element already present — should return immediately
    page.wait_for_selector("#target")

    # Non-existent selector should raise after short timeout
    var got_error = False
    try:
        page.wait_for_selector("#nonexistent", 500)
    except:
        got_error = True
    assert_true(got_error, "timeout raises error")

    page.close()
    browser.close()


# ============================================================================
# Main
# ============================================================================


def main() raises:
    var passed = 0
    var failed = 0

    def run_test[test_fn: def () thin raises -> None](
        name: String,
        mut passed: Int,
        mut failed: Int,
    ):
        try:
            test_fn()
            print("  PASS:", name)
            passed += 1
        except e:
            print("  FAIL:", name, "-", String(e))
            failed += 1

    print("=== CDP Module Tests ===")
    print()

    # Unit tests (no browser)
    print("-- Unit Tests --")
    run_test[test_browser_init]("browser init", passed, failed)
    run_test[test_page_init]("page init", passed, failed)
    run_test[test_spawn_silent]("spawn_silent stdio + args", passed, failed)

    # Integration tests (require Chrome)
    var has_chrome = chrome_available()
    if has_chrome:
        print("-- Integration (Chrome) --")
        run_test[test_browser_launch_and_targets]("browser launch + targets", passed, failed)
        run_test[test_navigate_and_evaluate]("navigate + evaluate", passed, failed)
        run_test[test_click_and_type]("click + type_text", passed, failed)
        run_test[test_wait_for_selector]("wait_for_selector", passed, failed)
    else:
        print("-- Integration (SKIPPED — no Chrome/Chromium found) --")

    print()
    print(
        "Results: "
        + String(passed)
        + " passed, "
        + String(failed)
        + " failed, "
        + String(passed + failed)
        + " total"
    )
    if failed > 0:
        raise Error(String(failed) + " test(s) failed")

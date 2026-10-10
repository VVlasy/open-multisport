import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

// The card screen: the code as large as the display takes, a fresh one every
// three seconds (the official app's cadence), or one sentence saying why
// there is no code and what fixes it.
//
// The code is not drawn in the update that asks for it. A real watch kills a
// callback that runs too long, and a whole QR encode is several times that
// budget, so the encode is a QrCode.Job stepped from a timer every 50 ms
// while the last finished symbol stays on screen; a new symbol lands within
// a second of being asked for. See QrCode.mc.
class CardView extends WatchUi.View {

    const REDRAW_MILLIS = 3000;
    const STEP_MILLIS = 50;
    // Quiet zone around the symbol, in modules, as the spec asks.
    const QUIET_MODULES = 2;

    private var _timer as Timer.Timer?;
    private var _stepTimer as Timer.Timer?;
    // The symbol on screen and the second it encodes.
    private var _symbol as QrCode.Symbol?;
    private var _symbolSecond as Number = -1;
    // The encode under way, if any, and the second it is for.
    private var _job as QrCode.Job?;
    private var _jobSecond as Number = -1;
    private var _jobStartedAt as Number = 0;
    private var _tooLong as Boolean = false;

    function initialize() {
        View.initialize();
    }

    function onShow() as Void {
        _timer = new Timer.Timer();
        _timer.start(method(:tick), REDRAW_MILLIS, true);
        reload();
    }

    function onHide() as Void {
        if (_timer != null) { _timer.stop(); }
        _timer = null;
        dropJob();
    }

    function tick() as Void {
        WatchUi.requestUpdate();
    }

    // Storage changed under us - the phone said something. Drop the symbol
    // and any encode so the next draw re-reads everything.
    function reload() as Void {
        _symbol = null;
        _symbolSecond = -1;
        _tooLong = false;
        dropJob();
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_WHITE);
        dc.clear();

        var now = Time.now().value();
        var nowMillis = now.toLong() * 1000l;

        if (Custody.canShowCode(nowMillis)) {
            if (_tooLong) {
                drawCentred(dc, [str(Rez.Strings.CodeTooLong)], Graphics.COLOR_RED);
                return;
            }
            // A fresh symbol every REDRAW_MILLIS, built in the background;
            // the one on screen stays until it lands.
            if (_job == null && (_symbol == null || now - _symbolSecond >= REDRAW_MILLIS / 1000)) {
                startJob(now);
            }
            var symbol = _symbol;
            if (symbol != null) {
                drawSymbol(dc, symbol);
            } else {
                drawCentred(dc, [str(Rez.Strings.PreparingCode)], Graphics.COLOR_DK_GRAY);
            }
            return;
        }
        dropJob();
        drawUnavailable(dc, nowMillis);
    }

    // ── The encode, in steps ──────────────────────────────────────────

    private function startJob(nowSeconds as Number) as Void {
        var card = Custody.card();
        var id = Custody.installationId();
        if (card == null || id == null) { return; }
        var payload = VisitCode.generate(
            (card.get("cardServiceId") as Number),
            id,
            card.get("countryCode") as String,
            card.get("countryWindId") as Number,
            nowSeconds,
            false
        );
        // Level L: the visit code is long, and at L it packs into version 5
        // (37 modules a side) rather than the version 6 the Apple screens
        // draw at M - one module step bigger on a 260px round display, which
        // is what makes it scannable there. QrCodeTest pins both.
        _job = new QrCode.Job(payload, QrCode.LEVEL_L);
        _jobSecond = nowSeconds;
        _jobStartedAt = System.getTimer();
        var timer = new Timer.Timer();
        _stepTimer = timer;
        timer.start(method(:stepJob), STEP_MILLIS, true);
    }

    // One step of the encode per timer tick: each is a bounded piece of
    // work, which is the whole point.
    function stepJob() as Void {
        var job = _job;
        if (job == null) {
            dropJob();
            return;
        }
        if (!job.step()) { return; }
        var symbol = job.symbol;
        var elapsed = System.getTimer() - _jobStartedAt;
        dropJob();
        if (symbol != null) {
            _symbol = symbol;
            _symbolSecond = _jobSecond;
        } else {
            _tooLong = true;
        }
        // Kept in the app's log on the watch (GARMIN/Apps/LOGS/<app>.TXT, if
        // it exists) and the simulator console: how long a code takes here.
        System.println("qr: " + job.steps + " steps, " + elapsed + " ms");
        WatchUi.requestUpdate();
    }

    private function dropJob() as Void {
        if (_stepTimer != null) { _stepTimer.stop(); }
        _stepTimer = null;
        _job = null;
    }

    // ── Drawing ───────────────────────────────────────────────────────

    private function drawSymbol(dc as Dc, symbol as QrCode.Symbol) as Void {
        var width = dc.getWidth();
        var height = dc.getHeight();
        // The largest square that fits inside the display with the quiet zone;
        // on a round face that is the inscribed square, which is why the code
        // is drawn as big as it is and nothing else shares the screen.
        var side = width < height ? width : height;
        var modules = symbol.size + 2 * QUIET_MODULES;
        var scale = side / modules;
        if (scale < 1) { scale = 1; }
        var drawn = scale * symbol.size;
        var originX = (width - drawn) / 2;
        var originY = (height - drawn) / 2;

        // One rectangle per run of dark modules, worked out when the symbol
        // was: a 37x37 symbol is some 700 calls rather than 1369 tests.
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_WHITE);
        var runs = symbol.runs;
        for (var k = 0; k < runs.size(); k += 3) {
            dc.fillRectangle(originX + runs[k] * scale, originY + runs[k + 1] * scale, runs[k + 2] * scale, scale);
        }
    }

    private function drawUnavailable(dc as Dc, nowMillis as Long) as Void {
        var lines = [] as Array<String>;
        var colour = Graphics.COLOR_DK_GRAY;
        var card = Custody.card();

        if (Custody.isSignedOut() || card == null) {
            lines.add(str(Rez.Strings.NoCard));
            lines.add(str(Rez.Strings.NoCardDetail));
        } else if (Custody.isRevoked()) {
            colour = Graphics.COLOR_RED;
            var reason = Custody.revokeReason();
            if (reason != null && reason.equals("CARD_ELSEWHERE")) {
                lines.add(str(Rez.Strings.CardElsewhere));
                lines.add(str(Rez.Strings.CardElsewhereDetail));
            } else if (reason != null && reason.equals("NOT_SET_UP")) {
                lines.add(str(Rez.Strings.NotSetUp));
                lines.add(str(Rez.Strings.NotSetUpDetail));
            } else {
                lines.add(str(Rez.Strings.CardRemoved));
                lines.add(str(Rez.Strings.CardRemovedDetail));
            }
        } else if (!Custody.isTransferred()) {
            lines.add(str(Rez.Strings.CardOnPhone));
            lines.add(str(Rez.Strings.CardOnPhoneDetail));
        } else if (Custody.hasDrifted()) {
            colour = Graphics.COLOR_RED;
            lines.add(str(Rez.Strings.CardElsewhere));
            lines.add(str(Rez.Strings.CardElsewhereDetail));
        } else {
            colour = Graphics.COLOR_ORANGE;
            lines.add(str(Rez.Strings.ConfirmCard));
            lines.add(str(Rez.Strings.ConfirmCardDetail));
        }

        var number = card != null ? card.get("number") : null;
        if (number instanceof String) { lines.add(number as String); }
        drawCentred(dc, lines, colour);
    }

    private function drawCentred(dc as Dc, lines as Array<String>, colour as Number) as Void {
        var width = dc.getWidth();
        var height = dc.getHeight();
        var fonts = [Graphics.FONT_SMALL, Graphics.FONT_XTINY, Graphics.FONT_XTINY] as Array<Graphics.FontDefinition>;
        var y = height / 2 - 40;
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        for (var i = 0; i < lines.size(); i++) {
            var font = fonts[i < fonts.size() ? i : fonts.size() - 1];
            if (i == 1) { dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT); }
            var fitted = Graphics.fitTextToArea(lines[i], font, width - 40, height, true);
            var wrapped = fitted != null ? (fitted as String) : lines[i];
            dc.drawText(width / 2, y, font, wrapped, Graphics.TEXT_JUSTIFY_CENTER);
            y += dc.getTextDimensions(wrapped, font)[1] + 6;
        }
    }

    private function str(id as ResourceId) as String {
        return WatchUi.loadResource(id) as String;
    }
}

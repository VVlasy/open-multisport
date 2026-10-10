import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

// The card screen: the code as large as the display takes, redrawn from the
// clock every three seconds (the official app's cadence), or one sentence
// saying why there is no code and what fixes it.
class CardView extends WatchUi.View {

    const REDRAW_MILLIS = 3000;
    // Quiet zone around the symbol, in modules, as the spec asks.
    const QUIET_MODULES = 2;

    private var _timer as Timer.Timer?;
    private var _symbol as QrCode.Symbol?;
    private var _symbolSecond as Number = -1;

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
    }

    function tick() as Void {
        WatchUi.requestUpdate();
    }

    // Storage changed under us - the phone said something. Drop the cached
    // symbol so the next draw re-reads everything.
    function reload() as Void {
        _symbol = null;
        _symbolSecond = -1;
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_WHITE);
        dc.clear();

        var now = Time.now().value();
        var nowMillis = now.toLong() * 1000l;

        if (Custody.canShowCode(nowMillis)) {
            drawCode(dc, now);
            return;
        }
        drawUnavailable(dc, nowMillis);
    }

    private function drawCode(dc as Dc, nowSeconds as Number) as Void {
        var symbol = symbolFor(nowSeconds);
        if (symbol == null) {
            drawCentred(dc, [WatchUi.loadResource(Rez.Strings.CodeTooLong) as String], Graphics.COLOR_RED);
            return;
        }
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

        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_WHITE);
        for (var y = 0; y < symbol.size; y++) {
            // Runs of dark modules drawn as one rectangle each: a 41x41
            // symbol is 1681 fillRectangle calls otherwise, which a slower
            // watch feels.
            var x = 0;
            while (x < symbol.size) {
                if (!symbol.isDark(x, y)) { x++; continue; }
                var run = x;
                while (run < symbol.size && symbol.isDark(run, y)) { run++; }
                dc.fillRectangle(originX + x * scale, originY + y * scale, (run - x) * scale, scale);
                x = run;
            }
        }
    }

    // Re-encodes once per second at most; the timer redraws every three.
    private function symbolFor(nowSeconds as Number) as QrCode.Symbol? {
        if (_symbol != null && _symbolSecond == nowSeconds) { return _symbol; }
        var card = Custody.card();
        var id = Custody.installationId();
        if (card == null || id == null) { return null; }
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
        _symbol = QrCode.encode(payload, QrCode.LEVEL_L);
        _symbolSecond = nowSeconds;
        return _symbol;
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

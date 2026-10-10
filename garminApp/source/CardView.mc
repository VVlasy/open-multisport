import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

// The card screen, two pages. The code page: the code as large as the
// display takes, a fresh one every three seconds (the official app's
// cadence), or one sentence saying why there is no code and what fixes it.
// The card page, a tap or a sideways swipe away: the photo, whose card it
// is, its number and plan, whether it is active and until when it is
// confirmed - what the Apple and Wear OS apps show beside their codes. It
// is taller than the screen and scrolls: under the finger on a touch
// screen, a page at a time on the keys, both eased by WatchUi.animate.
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
    // 0 is the code, 1 the card's face.
    private var _page as Number = 0;
    // How far the card page's content has moved up, in pixels. Public, as
    // WatchUi.animate drives it by name; Numeric, as the animator sets
    // fractions on the way.
    var scrollOffset as Numeric = 0;
    private var _contentHeight as Number = 0;
    private var _screenHeight as Number = 0;
    // The member's photo, painted (Avatar.Builder) - or being painted.
    private var _avatar as Avatar.Builder?;
    private var _avatarBuilder as Avatar.Builder?;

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

    // Code to card and back. The encode in hand is dropped on the way to
    // the card page - the code page asks for a fresh one on return.
    function togglePage() as Void {
        _page = 1 - _page;
        WatchUi.cancelAllAnimations();
        scrollOffset = 0;
        if (_page == 1) { dropJob(); }
        WatchUi.requestUpdate();
    }

    function isCardPage() as Boolean { return _page == 1; }

    // A key press's worth of scrolling.
    function pageHeight() as Number { return _screenHeight * 6 / 10; }

    // Under the finger: no easing, and any easing under way is dropped.
    function scrollBy(delta as Number) as Void {
        WatchUi.cancelAllAnimations();
        scrollOffset = clampScroll(scrollOffset.toNumber() + delta);
        WatchUi.requestUpdate();
    }

    // Eased to a stop: a key press, a flick, the tail of a drag.
    function fling(delta as Number) as Void {
        var from = scrollOffset.toNumber();
        var target = clampScroll(from + delta);
        if (target == from) { return; }
        WatchUi.cancelAllAnimations();
        WatchUi.animate(self, :scrollOffset, WatchUi.ANIM_TYPE_EASE_OUT, from, target, 0.35, null);
    }

    private function clampScroll(value as Number) as Number {
        var max = _contentHeight - _screenHeight;
        if (max < 0) { max = 0; }
        if (value < 0) { return 0; }
        return value > max ? max : value;
    }

    // Storage changed under us - the phone said something. Drop the symbol
    // and any encode so the next draw re-reads everything.
    function reload() as Void {
        _symbol = null;
        _symbolSecond = -1;
        _tooLong = false;
        _avatar = null;
        dropJob();
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Dc) as Void {
        var now = Time.now().value();
        var nowMillis = now.toLong() * 1000l;

        if (_page == 1) {
            drawFace(dc, nowMillis);
            return;
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_WHITE);
        dc.clear();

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
        startStepping();
    }

    private function startAvatar(photo as ByteArray) as Void {
        _avatarBuilder = new Avatar.Builder(photo, Custody.photoWidth(), Custody.photoHeight());
        startStepping();
    }

    private function startStepping() as Void {
        if (_stepTimer != null) { return; }
        var timer = new Timer.Timer();
        _stepTimer = timer;
        timer.start(method(:stepJob), STEP_MILLIS, true);
    }

    // One step of the encode per timer tick: each is a bounded piece of
    // work, which is the whole point.
    function stepJob() as Void {
        var builder = _avatarBuilder;
        if (builder != null) {
            if (!builder.step()) { return; }
            _avatar = builder;
            _avatarBuilder = null;
            if (_job == null) { dropJob(); }
            WatchUi.requestUpdate();
            return;
        }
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
        _avatarBuilder = null;
    }

    // ── Drawing ───────────────────────────────────────────────────────

    private function drawSymbol(dc as Dc, symbol as QrCode.Symbol) as Void {
        var width = dc.getWidth();
        var height = dc.getHeight();
        // The largest square that fits inside the display with the quiet zone.
        // On a round face that is the inscribed square - the diameter over
        // the square root of two - not the width: a square the width of the
        // circle loses its corners, and three of them are finders.
        var side = width < height ? width : height;
        var shape = System.getDeviceSettings().screenShape;
        if (shape == System.SCREEN_SHAPE_ROUND || shape == System.SCREEN_SHAPE_SEMI_ROUND) {
            side = (side * 7071) / 10000;
        }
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

    // The card's face, scrolled by scrollOffset: the photo, the holder, the
    // number, the plan, a line on whether the card is active and where the
    // code is, how long it is confirmed for, and the way back. Dark, as a
    // watch page is; the code page is white for the reader's sake. The
    // content's height is measured as it is drawn, which is what the scroll
    // is clamped to.
    private function drawFace(dc as Dc, nowMillis as Long) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        var width = dc.getWidth();
        var height = dc.getHeight();
        _screenHeight = height;
        var cx = width / 2;
        var card = Custody.card();

        if (card == null || Custody.isSignedOut()) {
            _contentHeight = height;
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, height / 2, Graphics.FONT_SMALL, str(Rez.Strings.NoCard), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }

        var top = -scrollOffset.toNumber();
        var y = top + height * 9 / 100;

        // The photo if the phone sent one - painted once per launch, a few
        // rows per tick - else the mark.
        var photo = Custody.photo();
        var avatar = _avatar;
        if (photo != null && avatar == null && _avatarBuilder == null && Avatar.supported()) {
            startAvatar(photo);
        }
        var face = avatar != null ? avatar.bitmap : null;
        var side = height * 42 / 100;
        if (face != null) {
            dc.drawScaledBitmap(cx - side / 2, y, side, side, face);
        } else {
            var mark = WatchUi.loadResource(Rez.Drawables.LauncherIcon) as WatchUi.BitmapResource;
            dc.drawBitmap(cx - mark.getWidth() / 2, y + (side - mark.getHeight()) / 2, mark);
        }
        y += side + height * 4 / 100;

        var holder = card.get("holder");
        var number = card.get("number");
        var plan = card.get("plan");
        var active = card.get("active");

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        if (holder instanceof String && (holder as String).length() > 0) {
            drawFitted(dc, cx, y, Graphics.FONT_MEDIUM, holder as String, width - 40);
            y += dc.getFontHeight(Graphics.FONT_MEDIUM) + 2;
        }
        if (number instanceof String) {
            drawFitted(dc, cx, y, Graphics.FONT_LARGE, number as String, width - 30);
            y += dc.getFontHeight(Graphics.FONT_LARGE) + 2;
        }
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        if (plan instanceof String && (plan as String).length() > 0) {
            drawFitted(dc, cx, y, Graphics.FONT_SMALL, plan as String, width - 40);
            y += dc.getFontHeight(Graphics.FONT_SMALL) + 6;
        }

        // Active or not, then where the code is: here, on the phone, or
        // withheld - the same reasons the code page spells out.
        var status;
        var colour;
        if (active instanceof Boolean && !(active as Boolean)) {
            status = str(Rez.Strings.Inactive);
            colour = Graphics.COLOR_RED;
        } else if (Custody.canShowCode(nowMillis)) {
            status = str(Rez.Strings.CodeHere);
            colour = Graphics.COLOR_GREEN;
        } else if (!Custody.isTransferred() && !Custody.isRevoked()) {
            status = str(Rez.Strings.CardOnPhone);
            colour = Graphics.COLOR_LT_GRAY;
        } else {
            status = str(Rez.Strings.CodeWithheld);
            colour = Graphics.COLOR_ORANGE;
        }
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        drawFitted(dc, cx, y, Graphics.FONT_TINY, status, width - 40);
        y += dc.getFontHeight(Graphics.FONT_TINY) + 4;

        // How long the phone's last confirmation is good for.
        var until = Custody.leaseExpiresAt();
        if (Custody.isTransferred() && until != null && !Custody.hasDrifted()) {
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            var line = Lang.format(str(Rez.Strings.ConfirmedUntil), [clockText(until)]);
            drawFitted(dc, cx, y, Graphics.FONT_XTINY, line, width - 40);
            y += dc.getFontHeight(Graphics.FONT_XTINY) + 4;
        }

        dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
        drawFitted(dc, cx, y, Graphics.FONT_XTINY, str(Rez.Strings.TapForCode), width - 40);
        y += dc.getFontHeight(Graphics.FONT_XTINY);

        _contentHeight = (y - top) + height * 12 / 100;
    }

    // "Tue 14:32", in the watch's clock, for a moment in epoch millis.
    private function clockText(millis as Long) as String {
        var info = Time.Gregorian.info(new Time.Moment((millis / 1000l).toNumber()), Time.FORMAT_MEDIUM);
        return Lang.format("$1$ $2$:$3$", [info.day_of_week, info.hour, info.min.format("%02d")]);
    }

    // Centred at (cx, top), shrunk to the width by truncation if it has to be.
    private function drawFitted(dc as Dc, cx as Number, top as Number, font as Graphics.FontDefinition, text as String, maxWidth as Number) as Void {
        var fitted = Graphics.fitTextToArea(text, font, maxWidth, dc.getFontHeight(font) + 2, true);
        dc.drawText(cx, top, font, fitted != null ? (fitted as String) : text, Graphics.TEXT_JUSTIFY_CENTER);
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

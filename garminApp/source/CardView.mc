import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

// The card screen: one tall page that scrolls, laid out as the Wear OS app
// lays its own out. At rest, the screen the reader sees - the clock in the
// strip above, the code as large as the circle takes on a white panel, a
// line below saying where the card is. Below that, a scroll or a tap away,
// the profile: the member's photo beside the holder's name and the card
// number, the card's art with its status and plan, the visits left this
// period, and until when the phone's last confirmation is good. A tap on
// the upper two thirds of the screen brings the code back, on the lower
// third the profile: a crown-scroll on a wrist is fiddly with someone
// waiting at a desk, as the Wear app puts it; a tap is not. A tap on the
// photo itself shows it the size of the screen, for the person at the desk
// comparing it with a face; a tap anywhere puts it away, as does its own
// five-second timer.
//
// Nothing heavy runs inside a screen update. A real watch kills a callback
// that runs too long, and a whole QR encode or a photo's painting is
// several times that budget, so both are jobs stepped from a 50 ms timer
// while the last finished result stays on screen. See QrCode.mc, Avatar.mc.
class CardView extends WatchUi.View {

    const REDRAW_MILLIS = 3000;
    const STEP_MILLIS = 50;
    // Quiet zone around the symbol, in modules, as the spec asks: the white
    // panel's margin.
    const QUIET_MODULES = 2;

    private var _timer as Timer.Timer?;
    private var _stepTimer as Timer.Timer?;
    // The symbol on screen and the second it encodes; the encode under way.
    private var _symbol as QrCode.Symbol?;
    private var _symbolSecond as Number = -1;
    private var _job as QrCode.Job?;
    private var _jobSecond as Number = -1;
    private var _jobStartedAt as Number = 0;
    private var _tooLong as Boolean = false;

    // The photo and the card's art, painted - and the one being painted.
    private var _avatar as Avatar.Builder?;
    private var _art as Avatar.Builder?;
    private var _painting as Avatar.Builder?;
    private var _paintingArt as Boolean = false;

    // How far the content has moved up, in pixels. Public, as WatchUi.animate
    // drives it by name; Numeric, as the animator sets fractions on the way.
    var scrollOffset as Numeric = 0;
    private var _contentHeight as Number = 0;
    private var _screenHeight as Number = 0;
    private var _profileHeight as Number = 0;

    // Where the photo was last drawn on the screen - a side of 0 when it was
    // not - so a tap can tell it is the target; and whether it is up at the
    // size of the screen, with the timer that takes it down again.
    private var _avatarX as Number = 0;
    private var _avatarY as Number = 0;
    private var _avatarSide as Number = 0;
    private var _showingPhoto as Boolean = false;
    private var _photoTimer as Timer.Timer?;
    const PHOTO_MILLIS = 5000;

    // Whether the code was drawn at the last update, and when the mirror
    // last asked the phone for a word - logged on every change, so the
    // watch's reasons can be read back over USB.
    private var _codeShown as Boolean = false;
    private var _lastPing as Long = 0l;
    private var _screenWidth as Number = 0;

    // What a frame can reuse. A scroll redraws the whole screen many times
    // a second, and most of it is the same picture: the symbol was a few
    // hundred rectangles a frame, the photo and the art a scaling each, and
    // every line of text a fit to its width. Each is now made once and
    // blitted - the symbol into a two-colour bitmap the size of its panel,
    // the pictures at the size they are drawn - and the fits are kept by
    // their text, font and width until the content changes.
    private var _panelBitmap as Graphics.BufferedBitmapReference?;
    private var _panelSecond as Number = -1;
    private var _panelSide as Number = 0;
    private var _faceScaled as Graphics.BufferedBitmapReference?;
    private var _faceScaledFrom as Avatar.Builder?;
    private var _faceScaledSide as Number = 0;
    private var _artScaled as Graphics.BufferedBitmapReference?;
    private var _artScaledFrom as Avatar.Builder?;
    private var _artScaledW as Number = 0;
    private var _fitCache as Dictionary<String, String> = {} as Dictionary<String, String>;
    // The card as last read from Storage, and whether the pictures there have
    // been compared with the painted ones since the phone last spoke: both
    // were read every frame, the photo's nine kilobytes included.
    private var _card as Dictionary?;
    private var _cardDirty as Boolean = true;
    private var _mediaDirty as Boolean = true;
    // Everything else a frame needs that Storage, the clock or the lease
    // decide - whether a code may be drawn, the clock, the status, the
    // visits, the photo's standing, the sentences for a withheld code, the
    // name's wrap - refreshed once a second and on every message from the
    // phone, not once a frame: a scroll draws dozens of frames a second and
    // none of it changes between them.
    private var _factsAt as Long = -1l;
    private var _signedOut as Boolean = false;
    private var _canShow as Boolean = false;
    private var _mirroring as Boolean = false;
    private var _clock as String = "";
    private var _statusText as String = "";
    private var _statusColour as Number = Graphics.COLOR_LT_GRAY;
    private var _visitsLine as String?;
    private var _photoLine as String?;
    private var _photoColour as Number = Graphics.COLOR_LT_GRAY;
    private var _unavailable as Array<String>?;
    private var _unavailableColour as Number = Graphics.COLOR_LT_GRAY;
    private var _nameLines as String?;
    private var _nameFont as Graphics.FontDefinition = Graphics.FONT_TINY;
    private var _nameHeight as Number = 0;
    private var _nameWidth as Number = -1;
    private var _strings as Dictionary<ResourceId, String> = {} as Dictionary<ResourceId, String>;
    private var _round as Boolean? = null;

    function initialize() {
        View.initialize();
    }

    // The tap zones, as the watch itself sees them: three invisible buttons
    // in the layout, which the system hit-tests and turns into behaviours
    // (CardDelegate.onPreviousPage, onNextMode, onNextPage). A quick tap on
    // the epix reaches a delegate as a bare select with no position, so the
    // position has to be the layout's, not the event's. The top two fifths
    // are the code's; below that, the left half is the photo at the
    // profile, the right half the other page.
    function onLayout(dc as Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var split = h * 40 / 100;
        setLayout([
            zone(0, 0, w, split, :onPreviousPage),
            zone(0, split, w / 2, h - split, :onNextMode),
            zone(w / 2, split, w - w / 2, h - split, :onNextPage)
        ]);
    }

    private function zone(x as Number, y as Number, w as Number, h as Number, behavior as Symbol) as WatchUi.Button {
        return new WatchUi.Button({
            :locX => x, :locY => y, :width => w, :height => h,
            :behavior => behavior,
            :background => Graphics.COLOR_TRANSPARENT,
            :stateDefault => Graphics.COLOR_TRANSPARENT,
            :stateHighlighted => Graphics.COLOR_TRANSPARENT,
            :stateSelected => Graphics.COLOR_TRANSPARENT,
            :stateDisabled => Graphics.COLOR_TRANSPARENT
        });
    }

    function onShow() as Void {
        _timer = new Timer.Timer();
        _timer.start(method(:tick), REDRAW_MILLIS, true);
        reload();
    }

    function onHide() as Void {
        if (_timer != null) { _timer.stop(); }
        _timer = null;
        hidePhoto();
        dropAll();
    }

    // ── The photo, full screen ────────────────────────────────────────

    // Whether (x, y) lands on the photo as last drawn, and there is a photo
    // to enlarge. The zone is generous, because a finger on a wrist is not
    // a pointer and the release that reports it lands a little off where
    // the tap began: the left half of the screen from half a photo above
    // the photo to half a photo below - and, with the column scrolled to
    // the profile, the whole lower-left quarter of the screen as well, which
    // is where the photo sits then. Logged, so a tap that did nothing can be
    // read back off the watch over USB.
    function hasPhotoAt(x as Number, y as Number) as Boolean {
        var hit = false;
        if (_avatarSide > 0) {
            // At the profile, the left half of the screen is the photo, by x
            // alone: this watch reports a held touch at y = 0, so a vertical
            // test is a test that fails. At the code, the photo's own
            // rectangle, when it is peeking in.
            if (!isAtCode()) {
                hit = x < _screenWidth / 2;
            } else {
                var slack = _avatarSide / 2;
                hit = x <= _avatarX + _avatarSide + slack
                    && y >= _avatarY - slack && y <= _avatarY + _avatarSide + slack;
            }
        }
        System.println("tap " + x + "," + y + " photo at " + _avatarX + "," + _avatarY + " side " + _avatarSide + " -> " + hit);
        return hit;
    }

    function isShowingPhoto() as Boolean { return _showingPhoto; }

    // One timer, made once and restarted: a watch allows only a few, and
    // the clock and the painter already hold two.
    function showPhoto() as Void {
        if (_avatar == null) { return; }
        _showingPhoto = true;
        var timer = _photoTimer;
        if (timer == null) {
            timer = new Timer.Timer();
            _photoTimer = timer;
        } else {
            timer.stop();
        }
        timer.start(method(:hidePhoto), PHOTO_MILLIS, false);
        WatchUi.requestUpdate();
    }

    function hidePhoto() as Void {
        if (_photoTimer != null) { (_photoTimer as Timer.Timer).stop(); }
        if (!_showingPhoto) { return; }
        _showingPhoto = false;
        WatchUi.requestUpdate();
    }

    function tick() as Void {
        WatchUi.requestUpdate();
    }

    // Storage changed under us - the phone said something. Anything under
    // way is dropped and the next draw re-reads Storage; the symbol and the
    // painted pictures stay. The code page asks for a fresh symbol on its
    // own cadence, and the profile repaints a picture only when the bytes
    // in Storage no longer match the one painted - every attestation and
    // sync used to blank them for half a second.
    function reload() as Void {
        _symbolSecond = -1;
        _tooLong = false;
        _cardDirty = true;
        _mediaDirty = true;
        _nameLines = null;
        _fitCache = {} as Dictionary<String, String>;
        dropAll();
        WatchUi.requestUpdate();
    }

    // Round, or near enough: read once; the screen does not change shape.
    private function isRound() as Boolean {
        var round = _round;
        if (round == null) {
            var shape = System.getDeviceSettings().screenShape;
            round = shape == System.SCREEN_SHAPE_ROUND || shape == System.SCREEN_SHAPE_SEMI_ROUND;
            _round = round;
        }
        return round;
    }

    // ── Scrolling ─────────────────────────────────────────────────────

    function screenHeight() as Number { return _screenHeight; }

    // A key press's worth.
    function pageHeight() as Number { return _screenHeight * 6 / 10; }

    // Whether the code's screen, rather than the profile's, is the nearer.
    function isAtCode() as Boolean { return scrollOffset.toNumber() < maxScroll() / 2; }

    // To the code (true) or the profile (false), eased.
    function jump(toCode as Boolean) as Void {
        flingTo(toCode ? 0 : maxScroll());
    }

    // Under the finger: no easing, and any easing under way is dropped.
    function scrollBy(delta as Number) as Void {
        WatchUi.cancelAllAnimations();
        scrollOffset = clampScroll(scrollOffset.toNumber() + delta);
        WatchUi.requestUpdate();
    }

    // Eased to a stop: a key press, a flick, the tail of a drag.
    function fling(delta as Number) as Void {
        flingTo(clampScroll(scrollOffset.toNumber() + delta));
    }

    private function flingTo(target as Number) as Void {
        var from = scrollOffset.toNumber();
        if (target == from) { return; }
        WatchUi.cancelAllAnimations();
        WatchUi.animate(self, :scrollOffset, WatchUi.ANIM_TYPE_EASE_OUT, from, target, 0.35, null);
    }

    private function maxScroll() as Number {
        var max = _contentHeight - _screenHeight;
        return max < 0 ? 0 : max;
    }

    private function clampScroll(value as Number) as Number {
        var max = maxScroll();
        if (value < 0) { return 0; }
        return value > max ? max : value;
    }

    // ── Drawing ───────────────────────────────────────────────────────

    function onUpdate(dc as Dc) as Void {
        var height = dc.getHeight();
        _screenHeight = height;
        _screenWidth = dc.getWidth();
        var nowMillis = Time.now().value().toLong() * 1000l;

        // The layout first - the zones draw nothing, but the system keeps
        // them live through it - then the page over it.
        View.onUpdate(dc);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        _avatarSide = 0;

        // The photo over everything, the largest square the screen takes -
        // the whole of a round face, its corners painted black at birth.
        // The page under it keeps its place and comes back as it was.
        if (_showingPhoto && drawPhotoFull(dc)) { return; }

        refreshFacts(nowMillis);
        var card = _card;
        if (card == null || _signedOut) {
            _contentHeight = height;
            drawCentred(dc, [str(Rez.Strings.NoCard), str(Rez.Strings.NoCardDetail)], Graphics.COLOR_LT_GRAY, height / 2 - 40);
            return;
        }

        // The code's screen, then the profile, as tall as its content plus
        // room to clear the bezel - measured as it is drawn, so the scroll
        // ends where the content does rather than a screen later.
        // The profile begins right under the code's status line - the slot
        // the bent line straightens into - so that, scrolled to the bottom,
        // the foot of the code is still in view above the name, as on Wear.
        var profileTop = height - codeGap(dc) / 2 + dc.getFontHeight(Graphics.FONT_XTINY) / 2;
        if (_profileHeight == 0) { _profileHeight = height; }
        _contentHeight = profileTop + _profileHeight;
        var top = -scrollOffset.toNumber();
        if (top + height > 0) { drawCodeScreen(dc, top, nowMillis, card); }
        if (top + profileTop < height) { drawProfile(dc, top + profileTop, nowMillis, card); }
    }

    // The once-a-second reads: see the fields above.
    private function refreshFacts(nowMillis as Long) as Void {
        if (!_cardDirty && _factsAt >= 0l && nowMillis - _factsAt < 1000l) { return; }
        _factsAt = nowMillis;
        if (_cardDirty) {
            _card = Custody.card();
            _cardDirty = false;
        }
        _clock = clockNow();
        _signedOut = Custody.isSignedOut();
        var card = _card;
        if (card == null) { return; }
        _canShow = Custody.canShowCode(nowMillis);
        _mirroring = Custody.isMirroring();
        var statusLine = cardStatusLine(card);
        _statusText = statusLine[0] as String;
        _statusColour = statusLine[1] as Number;
        var leftCount = Custody.visitsLeft();
        var used = Custody.visitsUsed();
        if (leftCount >= 0) {
            _visitsLine = Lang.format(str(Rez.Strings.LeftThisPeriod), [leftCount]);
        } else if (used >= 0) {
            _visitsLine = Lang.format(str(Rez.Strings.VisitsUsed), [used]);
        } else {
            _visitsLine = null;
        }
        if (Custody.isPhotoRejected()) {
            _photoLine = str(Rez.Strings.PhotoRejectedLine);
            _photoColour = Graphics.COLOR_RED;
        } else if (Custody.isPhotoPending()) {
            _photoLine = str(Rez.Strings.PhotoPendingLine);
            _photoColour = Graphics.COLOR_ORANGE;
        } else {
            _photoLine = null;
        }
        _unavailable = _canShow ? null : unavailableLines(card);
    }

    // The strip above and below the code's panel: what the inscribed square
    // leaves of the height, halved.
    private function codeGap(dc as Dc) as Number {
        var width = dc.getWidth();
        var height = dc.getHeight();
        var side = width < height ? width : height;
        if (isRound()) { side = (side * 7071) / 10000; }
        return (height - side) / 2;
    }

    // The clock, the code on its panel - or the sentence saying why there is
    // none - and where the card is. [top] is where this screen's content
    // starts; at rest it is 0.
    private function drawCodeScreen(dc as Dc, top as Number, nowMillis as Long, card as Dictionary) as Void {
        var width = dc.getWidth();
        var height = dc.getHeight();
        var cx = width / 2;

        // The panel: the largest square the display takes, quiet zone and
        // all. On a round face that is the inscribed square - the diameter
        // over the square root of two - not the width: a square the width of
        // the circle loses its corners, and three of them are finders.
        var side = width < height ? width : height;
        if (isRound()) { side = (side * 7071) / 10000; }
        var gap = (height - side) / 2;
        var panelTop = top + gap;

        // The clock, in the strip above, as the Wear app keeps the system's.
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, top + gap / 2, Graphics.FONT_XTINY, _clock, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        var canShow = _canShow;
        if (canShow != _codeShown) {
            _codeShown = canShow;
            var last = Custody.lastPhoneContact();
            System.println("code: " + (canShow ? "shown" : "withheld") + " custody=" + Custody.custody()
                + " mirror=" + (Custody.mirrorId() != null) + " phone=" + System.getDeviceSettings().phoneConnected
                + " contactAge=" + (last != null ? ((nowMillis - last) / 1000l).toString() + "s" : "never"));
        }
        // A mirror keeps the phone talking: a check-in every minute, which
        // the phone answers with the sync, is what keeps the code drawn.
        if (_mirroring && nowMillis - _lastPing >= Custody.MIRROR_PING_MILLIS) {
            _lastPing = nowMillis;
            getApp().pingPhone();
        }
        if (!canShow) {
            dropQr();
            var lines = _unavailable;
            if (lines != null) { drawCentred(dc, lines, _unavailableColour, panelTop + side / 2 - 40); }
            return;
        }
        if (_tooLong) {
            drawCentred(dc, [str(Rez.Strings.CodeTooLong)], Graphics.COLOR_RED, panelTop + side / 2 - 12);
        } else {
            // A fresh symbol every REDRAW_MILLIS, built in the background;
            // the one on screen stays until it lands.
            var nowSeconds = (nowMillis / 1000l).toNumber();
            if (_job == null && (_symbol == null || nowSeconds - _symbolSecond >= REDRAW_MILLIS / 1000)) {
                startJob(nowSeconds);
            }
            var symbol = _symbol;
            if (symbol != null) {
                drawSymbol(dc, symbol, cx - side / 2, panelTop, side);
            } else {
                drawCentred(dc, [str(Rez.Strings.PreparingCode)], Graphics.COLOR_LT_GRAY, panelTop + side / 2 - 12);
            }
        }
        drawStatusLine(dc, top, gap, panelTop + side);
    }

    // The line under the code, the Wear app's: on a round face, at rest,
    // bent along the bottom edge the way the system bends the time along
    // the top; as the column scrolls by BEND_RANGE the circle's radius grows
    // until it is a line and the apex slides up to the slot the line keeps
    // in the column, so it arrives straight, riding with the profile. A
    // chevron sits between the code and the line while the column is at
    // rest, saying there is more. Square faces, and watches without vector
    // fonts, get the straight line in its slot.
    private function drawStatusLine(dc as Dc, top as Number, gap as Number, panelBottom as Number) as Void {
        var width = dc.getWidth();
        var height = dc.getHeight();
        var cx = width / 2;
        var text = str(Custody.isMirroring() ? Rez.Strings.OnPhone : Rez.Strings.OnThisWatch);
        var scroll = -top;
        var bendRange = height / 4;
        var straightness = scroll >= bendRange ? 1000 : scroll * 1000 / bendRange;   // per mille
        var slot = top + height - gap / 2;              // the line's place in the column
        var apexRest = height - gap / 2;                // where it sits on the edge, at rest
        var apex = apexRest - scroll * straightness / 1000;
        if (apex < -gap) { return; }
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);

        var bent = straightness < 950 && bentFont(dc);
        if (bent) {
            // The radius grows without bound as the column scrolls; its
            // centre sits above the apex by that much.
            var radius = (width / 2) * 1000 / (1000 - straightness * 9 / 10);
            dc.drawRadialText(cx, apex - radius, _bentFont as Graphics.VectorFont, text,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER, 270, radius,
                Graphics.RADIAL_TEXT_DIRECTION_COUNTER_CLOCKWISE);
        } else {
            dc.drawText(cx, straightness >= 950 ? slot : apex, Graphics.FONT_XTINY, text,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }

        // The chevron, for as long as the column is at rest.
        if (scroll < bendRange / 6) {
            var lineTop = apex - dc.getFontHeight(Graphics.FONT_XTINY) / 2;
            var y = panelBottom + (lineTop - panelBottom) / 2;
            var w = width * 2 / 100 + 4;
            dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(2);
            dc.drawLine(cx - w, y - w / 2, cx, y + w / 2);
            dc.drawLine(cx, y + w / 2, cx + w, y - w / 2);
            dc.setPenWidth(1);
        }
    }

    // A vector font the size of the small system font, for text along an
    // arc; null where the watch has none, or the face is square.
    private var _bentFont as Graphics.VectorFont?;
    private var _bentFontTried as Boolean = false;

    private function bentFont(dc as Dc) as Boolean {
        if (_bentFontTried) { return _bentFont != null; }
        _bentFontTried = true;
        var shape = System.getDeviceSettings().screenShape;
        if (shape != System.SCREEN_SHAPE_ROUND) { return false; }
        if (!(Graphics has :getVectorFont) || !(dc has :drawRadialText)) { return false; }
        _bentFont = Graphics.getVectorFont({
            :face => ["RobotoCondensedRegular", "RobotoRegular", "RobotoCondensedBold", "RobotoBold"],
            :size => dc.getFontHeight(Graphics.FONT_XTINY) * 9 / 10
        });
        return _bentFont != null;
    }

    // The symbol on a white panel of [side], the quiet zone its margin: one
    // rectangle per run of dark modules, worked out when the symbol was.
    private function drawSymbol(dc as Dc, symbol as QrCode.Symbol, x as Number, y as Number, side as Number) as Void {
        var modules = symbol.size + 2 * QUIET_MODULES;
        var scale = side / modules;
        if (scale < 1) { scale = 1; }
        var panel = scale * modules;
        var panelX = x + (side - panel) / 2;
        var panelY = y + (side - panel) / 2;
        if (Avatar.supported()) {
            var bitmap = _panelBitmap;
            if (bitmap == null || bitmap.get() == null || _panelSecond != _symbolSecond || _panelSide != side) {
                // Two colours, so the bitmap is a bit a pixel: a 300-pixel
                // panel is eleven kilobytes.
                bitmap = Graphics.createBufferedBitmap({ :width => panel, :height => panel, :palette => [Graphics.COLOR_WHITE, Graphics.COLOR_BLACK] });
                var surface = bitmap.get();
                if (surface != null) {
                    paintSymbol((surface as Graphics.BufferedBitmap).getDc(), symbol, 0, 0, scale, panel);
                    _panelBitmap = bitmap;
                    _panelSecond = _symbolSecond;
                    _panelSide = side;
                }
            }
            if (bitmap != null && bitmap.get() != null) {
                dc.drawBitmap(panelX, panelY, bitmap);
                return;
            }
        }
        paintSymbol(dc, symbol, panelX, panelY, scale, panel);
    }

    // The panel and the modules, at (x, y): one rectangle per run of dark
    // modules, worked out when the symbol was.
    private function paintSymbol(dc as Dc, symbol as QrCode.Symbol, x as Number, y as Number, scale as Number, panel as Number) as Void {
        var drawn = scale * symbol.size;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_WHITE);
        dc.fillRectangle(x, y, panel, panel);
        var originX = x + (panel - drawn) / 2;
        var originY = y + (panel - drawn) / 2;
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_WHITE);
        var runs = symbol.runs;
        for (var k = 0; k < runs.size(); k += 3) {
            dc.fillRectangle(originX + runs[k] * scale, originY + runs[k + 1] * scale, runs[k + 2] * scale, scale);
        }
    }

    // A painted picture at the size it is drawn, scaled once rather than
    // every frame; null while there is none to scale.
    private function scaledFace(side as Number) as Graphics.BufferedBitmapReference? {
        var source = _avatar;
        if (source == null || source.bitmap == null) { return null; }
        if (_faceScaled != null && _faceScaledFrom == source && _faceScaledSide == side && (_faceScaled as Graphics.BufferedBitmapReference).get() != null) { return _faceScaled; }
        var scaled = Graphics.createBufferedBitmap({ :width => side, :height => side });
        var surface = scaled.get();
        if (surface == null) { return null; }
        var sdc = (surface as Graphics.BufferedBitmap).getDc();
        sdc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        sdc.clear();
        sdc.drawScaledBitmap(0, 0, side, side, source.bitmap as Graphics.BufferedBitmapReference);
        _faceScaled = scaled;
        _faceScaledFrom = source;
        _faceScaledSide = side;
        return scaled;
    }

    private function scaledArt(w as Number, h as Number) as Graphics.BufferedBitmapReference? {
        var source = _art;
        if (source == null || source.bitmap == null) { return null; }
        if (_artScaled != null && _artScaledFrom == source && _artScaledW == w && (_artScaled as Graphics.BufferedBitmapReference).get() != null) { return _artScaled; }
        var scaled = Graphics.createBufferedBitmap({ :width => w, :height => h });
        var surface = scaled.get();
        if (surface == null) { return null; }
        var sdc = (surface as Graphics.BufferedBitmap).getDc();
        sdc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        sdc.clear();
        sdc.drawScaledBitmap(0, 0, w, h, source.bitmap as Graphics.BufferedBitmapReference);
        _artScaled = scaled;
        _artScaledFrom = source;
        _artScaledW = w;
        return scaled;
    }

    // The profile, the Wear app's: the photo at left; the holder, the number,
    // the art beside the status and the plan at right; then the visits, the
    // lease and the way back, centred. [top] is where its screen starts.
    private function drawProfile(dc as Dc, top as Number, nowMillis as Long, card as Dictionary) as Void {
        var width = dc.getWidth();
        var height = dc.getHeight();
        var cx = width / 2;
        var left = width * 8 / 100;
        var right = width * 94 / 100;
        var avatarSide = width * 34 / 100;
        var y = top + height * 5 / 100;

        ensurePainted();

        var face = scaledFace(avatarSide);
        if (face != null) {
            dc.drawBitmap(left, y, face);
            _avatarX = left;
            _avatarY = y;
            _avatarSide = avatarSide;
        } else {
            dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(left + avatarSide / 2, y + avatarSide / 2, avatarSide / 2);
            var mark = WatchUi.loadResource(Rez.Drawables.LauncherIcon) as WatchUi.BitmapResource;
            dc.drawBitmap(left + (avatarSide - mark.getWidth()) / 2, y + (avatarSide - mark.getHeight()) / 2, mark);
        }

        var tx = left + avatarSide + width * 3 / 100;
        var tw = right - tx;
        var ty = y;
        var holder = card.get("holder");
        var number = card.get("number");
        var plan = card.get("plan");

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        if (holder instanceof String && (holder as String).length() > 0) {
            // Up to two lines, as on Wear, and a smaller face before an
            // ellipsis: a name cut short is the one thing this row must not
            // do. Wrapped and measured once per width.
            if (_nameLines == null || _nameWidth != tw) {
                var name = holder as String;
                var nameFont = Graphics.FONT_TINY;
                if (dc.getTextWidthInPixels(name, nameFont) > 2 * tw - 8) { nameFont = Graphics.FONT_XTINY; }
                _nameLines = fitted(name, nameFont, tw, 2 * dc.getFontHeight(nameFont) + 4);
                _nameFont = nameFont;
                _nameHeight = dc.getTextDimensions(_nameLines as String, nameFont)[1];
                _nameWidth = tw;
            }
            dc.drawText(tx, ty, _nameFont, _nameLines as String, Graphics.TEXT_JUSTIFY_LEFT);
            ty += _nameHeight + 3;
        }
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        if (number instanceof String) {
            drawFitted(dc, tx, ty, Graphics.FONT_XTINY, number as String, tw, Graphics.TEXT_JUSTIFY_LEFT);
            ty += dc.getFontHeight(Graphics.FONT_XTINY) + 4;
        }

        // The art - or a card-shaped blank - beside the status and the plan.
        var artW = tw * 42 / 100;
        var artH = artW * 27 / 42;
        var art = scaledArt(artW, artH);
        if (art != null) {
            dc.drawBitmap(tx, ty, art);
        } else {
            dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(tx, ty, artW, artH, 3);
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(tx + artW / 4, ty + artH / 3, artW / 2, artH / 8);
        }
        var sx = tx + artW + width * 2 / 100;
        var sw = right - sx;
        dc.setColor(_statusColour, Graphics.COLOR_TRANSPARENT);
        drawFitted(dc, sx, ty, Graphics.FONT_XTINY, _statusText, sw, Graphics.TEXT_JUSTIFY_LEFT);
        var lineHeight = dc.getFontHeight(Graphics.FONT_XTINY);
        if (plan instanceof String && (plan as String).length() > 0) {
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            drawFitted(dc, sx, ty + lineHeight, Graphics.FONT_XTINY, plan as String, sw, Graphics.TEXT_JUSTIFY_LEFT);
        }
        ty += (artH > 2 * lineHeight ? artH : 2 * lineHeight) + 6;

        // Centred under the row: the visits, the lease, the way back.
        var y2 = ty > y + avatarSide ? ty : y + avatarSide;
        y2 += height * 4 / 100;
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        var visits = _visitsLine;
        if (visits != null) {
            drawFitted(dc, cx, y2, Graphics.FONT_XTINY, visits, width - 60, Graphics.TEXT_JUSTIFY_CENTER);
            y2 += lineHeight + 2;
        }
        // The photo's standing, when it is in the way of the code.
        var photoLine = _photoLine;
        if (photoLine != null) {
            dc.setColor(_photoColour, Graphics.COLOR_TRANSPARENT);
            drawFitted(dc, cx, y2, Graphics.FONT_XTINY, photoLine, width - 60, Graphics.TEXT_JUSTIFY_CENTER);
            y2 += lineHeight + 2;
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        }
        // Neither the lease's end nor a "tap for the code" line: the first
        // is a date nobody at a desk needs, the second says what the tap
        // zones already do.
        // What this page needs: its content and a margin that clears the
        // bottom of the circle, where the last line would otherwise sit.
        _profileHeight = (y2 - top) + height * 14 / 100;
    }

    // The photo at the size of the screen; false, and nothing drawn, if the
    // watch has reclaimed its bitmap in the meantime.
    private function drawPhotoFull(dc as Dc) as Boolean {
        var face = _avatar != null ? (_avatar as Avatar.Builder).bitmap : null;
        if (face == null || face.get() == null) {
            _showingPhoto = false;
            return false;
        }
        var width = dc.getWidth();
        var height = dc.getHeight();
        var side = width < height ? width : height;
        dc.drawScaledBitmap((width - side) / 2, (height - side) / 2, side, side, face);
        return true;
    }

    // [text, colour] for the card's status: by name as the phone last said
    // it, else by the card's active flag.
    private function cardStatusLine(card as Dictionary) as Array {
        var status = Custody.cardStatus();
        if (status != null) {
            if (status.equals("ACTIVE")) { return [str(Rez.Strings.StatusActive), Graphics.COLOR_GREEN]; }
            if (status.equals("SUSPENDED")) { return [str(Rez.Strings.StatusSuspended), Graphics.COLOR_ORANGE]; }
            if (status.equals("EXPIRED")) { return [str(Rez.Strings.StatusExpired), Graphics.COLOR_RED]; }
        }
        var active = card.get("active");
        if (active instanceof Boolean) {
            return (active as Boolean)
                ? [str(Rez.Strings.StatusActive), Graphics.COLOR_GREEN]
                : [str(Rez.Strings.Inactive), Graphics.COLOR_RED];
        }
        return [str(Rez.Strings.StatusUnknown), Graphics.COLOR_LT_GRAY];
    }

    // Why there is no code, in the panel's slot: the same sentences as before
    // the card page existed, with the card's number under them.
    private function unavailableLines(card as Dictionary) as Array<String> {
        var lines = [] as Array<String>;
        var colour = Graphics.COLOR_LT_GRAY;
        if (Custody.isPhotoRejected()) {
            colour = Graphics.COLOR_RED;
            lines.add(str(Rez.Strings.PhotoRejected));
            lines.add(str(Rez.Strings.PhotoRejectedDetail));
        } else if (Custody.isPhotoPending()) {
            colour = Graphics.COLOR_ORANGE;
            lines.add(str(Rez.Strings.PhotoPending));
            lines.add(str(Rez.Strings.PhotoPendingDetail));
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
        } else if (Custody.isMirroring()) {
            // The phone holds the card and sent the id for the mirror, but
            // is out of reach - or connected and yet to answer: the code
            // would be a duplicate nobody vouches for.
            colour = Graphics.COLOR_LT_GRAY;
            lines.add(str(System.getDeviceSettings().phoneConnected ? Rez.Strings.LookingForPhone : Rez.Strings.PhoneAway));
            lines.add(str(Rez.Strings.PhoneAwayDetail));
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
        var number = card.get("number");
        if (number instanceof String) { lines.add(number as String); }
        _unavailableColour = colour;
        return lines;
    }

    private function drawCentred(dc as Dc, lines as Array<String>, colour as Number, top as Number) as Void {
        var width = dc.getWidth();
        var height = dc.getHeight();
        var fonts = [Graphics.FONT_SMALL, Graphics.FONT_XTINY, Graphics.FONT_XTINY] as Array<Graphics.FontDefinition>;
        var y = top;
        dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
        for (var i = 0; i < lines.size(); i++) {
            var font = fonts[i < fonts.size() ? i : fonts.size() - 1];
            if (i == 1) { dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT); }
            var wrapped = fitted(lines[i], font, width - 60, height);
            dc.drawText(width / 2, y, font, wrapped, Graphics.TEXT_JUSTIFY_CENTER);
            y += dc.getTextDimensions(wrapped, font)[1] + 6;
        }
    }

    // One line at (x, top), truncated to [maxWidth] if it has to be.
    private function drawFitted(dc as Dc, x as Number, top as Number, font as Graphics.FontDefinition, text as String, maxWidth as Number, justify as Number) as Void {
        dc.drawText(x, top, font, fitted(text, font, maxWidth, dc.getFontHeight(font) + 2), justify);
    }

    // [text] fitted to [maxWidth] by [maxHeight] in [font], kept by the
    // three: the fit is the slow part of a line, and the line does not
    // change between frames.
    private function fitted(text as String, font as Graphics.FontDefinition, maxWidth as Number, maxHeight as Number) as String {
        var key = text + "|" + font + "|" + maxWidth + "|" + maxHeight;
        var kept = _fitCache.get(key);
        if (kept != null) { return kept; }
        if (_fitCache.size() > 40) { _fitCache = {} as Dictionary<String, String>; }
        var fit = Graphics.fitTextToArea(text, font, maxWidth, maxHeight, true);
        var result = fit != null ? (fit as String) : text;
        _fitCache.put(key, result);
        return result;
    }

    // "14:32", or "2:32 pm", as the watch is set.
    private function clockNow() as String {
        var clock = System.getClockTime();
        var hour = clock.hour;
        var suffix = "";
        if (!System.getDeviceSettings().is24Hour) {
            suffix = hour >= 12 ? " pm" : " am";
            hour = hour % 12;
            if (hour == 0) { hour = 12; }
        }
        return Lang.format("$1$:$2$$3$", [hour, clock.min.format("%02d"), suffix]);
    }


    private function str(id as ResourceId) as String {
        var kept = _strings.get(id);
        if (kept != null) { return kept; }
        var loaded = WatchUi.loadResource(id) as String;
        _strings.put(id, loaded);
        return loaded;
    }

    // ── The jobs, in steps ────────────────────────────────────────────

    private function startJob(nowSeconds as Number) as Void {
        var card = Custody.card();
        var id = Custody.codeId();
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

    // The photo first, then the art, one painter at a time: started when
    // the profile is drawn with bytes in Storage that no painted picture
    // matches - the first time, after the phone sent a different picture,
    // or after the watch reclaimed the bitmap's memory.
    private function ensurePainted() as Void {
        if (_painting != null || !Avatar.supported() || !_mediaDirty) { return; }
        var photo = Custody.photo();
        if (photo != null && !isPainted(_avatar, photo)) {
            _painting = new Avatar.Builder(photo, Custody.photoWidth(), Custody.photoHeight(), true);
            _paintingArt = false;
            startStepping();
            return;
        }
        var art = Custody.art();
        if (art != null && !isPainted(_art, art)) {
            _painting = new Avatar.Builder(art, Custody.artWidth(), Custody.artHeight(), false);
            _paintingArt = true;
            startStepping();
            return;
        }
        // Both painted as Storage has them: nothing to compare again until
        // the phone speaks.
        _mediaDirty = false;
    }

    private function isPainted(painted as Avatar.Builder?, bytes as ByteArray) as Boolean {
        if (painted == null) { return false; }
        var reference = painted.bitmap;
        if (reference == null || reference.get() == null) { return false; }
        return painted.signature == Avatar.signature(bytes);
    }

    private function startStepping() as Void {
        if (_stepTimer != null) { return; }
        var timer = new Timer.Timer();
        _stepTimer = timer;
        timer.start(method(:stepJob), STEP_MILLIS, true);
    }

    private function stopStepping() as Void {
        if (_stepTimer != null) { _stepTimer.stop(); }
        _stepTimer = null;
    }

    // One step of whatever is in hand per timer tick - a painter before the
    // encode - each a bounded piece of work, which is the whole point.
    function stepJob() as Void {
        var painting = _painting;
        if (painting != null) {
            if (!painting.step()) { return; }
            if (_paintingArt) { _art = painting; } else { _avatar = painting; }
            _painting = null;
            // The other picture may be waiting its turn.
            _mediaDirty = true;
            if (_job == null) { stopStepping(); }
            WatchUi.requestUpdate();
            return;
        }
        var job = _job;
        if (job == null) {
            stopStepping();
            return;
        }
        if (!job.step()) { return; }
        var symbol = job.symbol;
        var elapsed = System.getTimer() - _jobStartedAt;
        _job = null;
        stopStepping();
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

    // The encode only; a painter in hand carries on.
    private function dropQr() as Void {
        _job = null;
        if (_painting == null) { stopStepping(); }
    }

    private function dropAll() as Void {
        stopStepping();
        _job = null;
        _painting = null;
    }
}

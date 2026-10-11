import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Input, the Wear app's where a Garmin has the parts for it.
//
// A tap on the upper two thirds of the screen brings the code back, on the
// lower third the profile, as on Wear; the select key goes to whichever is
// not showing. A tap on the photo shows it the size of the screen, and while
// it is up any input puts it away first - a tap or the select key and
// nothing more, a key or a swipe and then what it asked for. The finger
// scrolls the content as it drags, a flick carries
// it on, and the up and down keys move a page at a time, all eased. The
// menu key (or a long press of up) asks the phone for the card afresh and
// re-states what this watch believes - after a lease has run out with the
// phone back in range, that is what brings the code back. Back on a revoke
// notice puts the notice away; otherwise it leaves the app, as it should.
class CardDelegate extends WatchUi.BehaviorDelegate {

    private var _view as CardView;
    private var _link as PhoneLink?;
    private var _dragY as Number = -1;
    private var _lastDelta as Number = 0;
    // Where the finger last left the screen, and when: on the epix a tap
    // never reaches onTap - it arrives as a plain onSelect, with no
    // coordinates - so the release just before it is what says where it
    // was. A select within this long of a release is that tap.
    private var _touchX as Number = -1;
    private var _touchY as Number = -1;
    private var _touchAt as Number = 0;
    const TOUCH_MILLIS = 1500;
    // A drag that barely moves and ends quickly is a tap the watch took for
    // a drag - most of a wrist's taps, by the log - and is handled as one
    // at the point it began. Up to this much travel, within this long.
    private var _dragStartX as Number = -1;
    private var _dragStartY as Number = -1;
    private var _dragStartedAt as Number = 0;
    private var _dragTravel as Number = 0;
    private var _tappedAt as Number = -100000;
    private var _dragStoppedAt as Number = -100000;
    const TAP_TRAVEL = 24;
    const TAP_MILLIS = 600;

    function initialize(view as CardView, link as PhoneLink?) {
        BehaviorDelegate.initialize();
        _view = view;
        _link = link;
    }

    // The select key - or, on a touch screen, a tap that came without its
    // coordinates: then the release just before it says where it was, and
    // it is handled as the tap it is.
    // The three tap zones of the layout (CardView.onLayout), as the
    // behaviours the watch turns them into. The top of the screen is the
    // code's; below it the left half is the photo at the profile, the
    // right half the other page; and a tap anywhere on the open photo puts
    // it away.
    function onPreviousPage() as Boolean {
        System.println("zone top");
        if (zoneTapped()) { return true; }
        _view.jump(true);
        return true;
    }

    function onNextMode() as Boolean {
        System.println("zone lower-left");
        if (zoneTapped()) { return true; }
        if (_view.isAtCode()) { _view.jump(false); } else { _view.showPhoto(); }
        return true;
    }

    function onNextPage() as Boolean {
        System.println("zone lower-right");
        if (zoneTapped()) { return true; }
        _view.jump(!_view.isAtCode());
        return true;
    }

    // What every zone does first: stamps the touch, so a release or a
    // select arriving for the same finger is not counted again, and puts
    // an open photo away.
    private function zoneTapped() as Boolean {
        var now = System.getTimer();
        if (_view.isShowingPhoto()) {
            if (now - _tappedAt > 600) { _view.hidePhoto(); }
            _tappedAt = now;
            return true;
        }
        if (now - _tappedAt < 400) { return true; }
        _tappedAt = now;
        return false;
    }

    // The START key - or a tap the watch could not place in a zone.
    function onSelect() as Boolean {
        var now = System.getTimer();
        if (_view.isShowingPhoto()) {
            if (now - _tappedAt > 600) { _view.hidePhoto(); }
            return true;
        }
        if (now - _tappedAt < 400) { return true; }
        if (_touchY >= 0 && now - _touchAt < TOUCH_MILLIS) {
            var x = _touchX;
            var y = _touchY;
            _touchY = -1;
            return tapped(x, y);
        }
        System.println("select, no position, " + (_view.isAtCode() ? "at code" : "at profile"));
        _view.jump(!_view.isAtCode());
        return true;
    }

    function onTap(event as WatchUi.ClickEvent) as Boolean {
        if (_view.isShowingPhoto()) {
            _view.hidePhoto();
            return true;
        }
        var xy = event.getCoordinates();
        _touchY = -1;
        return tapped(xy[0], xy[1]);
    }

    // The finger leaving the screen. By the watch's log most of a wrist's
    // touches end here and nowhere else - no tap, no select - so the
    // release is the tap, there and then, unless a drag just ended or the
    // touch was already handled. The select that may still follow is
    // waved off by the stamp.
    function onRelease(event as WatchUi.ClickEvent) as Boolean {
        var xy = event.getCoordinates();
        var now = System.getTimer();
        System.println("release " + xy[0] + "," + xy[1]);
        if (_view.isShowingPhoto()) {
            // The release of the hold that opened it is not a tap on it.
            if (now - _tappedAt > 600) {
                _view.hidePhoto();
                _tappedAt = now;
            }
            return true;
        }
        // Only a drag that really travelled stands in the way: a quick tap
        // can begin as a drag that never moves, and that must not silence
        // the release that is the tap.
        if (now - _tappedAt < 400) {
            System.println("release skipped: tapped " + (now - _tappedAt) + " ms ago");
            return false;
        }
        if (now - _dragStoppedAt < 300 && _dragTravel > TAP_TRAVEL) {
            System.println("release skipped: drag of " + _dragTravel + " px ended " + (now - _dragStoppedAt) + " ms ago");
            return false;
        }
        _dragStartY = -1;
        _touchY = -1;
        return tapped(xy[0], xy[1]);
    }

    // A touch held: the same, at the point held.
    function onHold(event as WatchUi.ClickEvent) as Boolean {
        var xy = event.getCoordinates();
        System.println("hold " + xy[0] + "," + xy[1]);
        if (_view.isShowingPhoto()) {
            if (System.getTimer() - _tappedAt > 600) {
                _view.hidePhoto();
                _tappedAt = System.getTimer();
            }
            return true;
        }
        if (System.getTimer() - _tappedAt < 400) { return false; }
        _dragStartY = -1;
        return tapped(xy[0], xy[1]);
    }

    // A tap at (x, y): the photo if it is there, else the code or the
    // profile by the screen's thirds.
    private function tapped(x as Number, y as Number) as Boolean {
        _tappedAt = System.getTimer();
        if (_view.hasPhotoAt(x, y)) {
            _view.showPhoto();
            return true;
        }
        _view.jump(y < _view.screenHeight() * 2 / 3);
        return true;
    }

    // Plainly, the card afresh from the phone and the watch's own check;
    // with the phone's developer mode on, a menu that also opens the
    // developer page (DeveloperView.mc).
    function onMenu() as Boolean {
        _view.hidePhoto();
        if (Custody.isDeveloper()) {
            var menu = new WatchUi.Menu2({ :title => "Open Multisport" });
            menu.addItem(new WatchUi.MenuItem("Refresh from phone", null, :refresh, null));
            menu.addItem(new WatchUi.MenuItem("Developer", "Status, server test", :developer, null));
            WatchUi.pushView(menu, new CardMenuDelegate(self, _view), WatchUi.SLIDE_UP);
            return true;
        }
        refresh();
        return true;
    }

    // The menu key's plain duty.
    function refresh() as Void {
        var link = _link;
        if (link != null) {
            link.requestSnapshot();
            link.checkIn();
        }
        getApp().verifyNow(true);
        _view.reload();
    }

    function onKey(event as WatchUi.KeyEvent) as Boolean {
        var key = event.getKey();
        if (key != WatchUi.KEY_UP && key != WatchUi.KEY_DOWN) {
            // Enter, menu and back reach onSelect, onMenu and onBack.
            return false;
        }
        _view.hidePhoto();
        _view.fling(key == WatchUi.KEY_DOWN ? _view.pageHeight() : -_view.pageHeight());
        return true;
    }

    function onSwipe(event as WatchUi.SwipeEvent) as Boolean {
        _view.hidePhoto();
        var direction = event.getDirection();
        if (direction == WatchUi.SWIPE_UP) {
            // A flick: momentum beyond the drag it arrived with.
            _view.fling(_view.pageHeight() / 2);
            return true;
        }
        if (direction == WatchUi.SWIPE_DOWN) {
            _view.fling(-_view.pageHeight() / 2);
            return true;
        }
        return false;
    }

    function onDrag(event as WatchUi.DragEvent) as Boolean {
        var xy = event.getCoordinates();
        var x = xy[0];
        var y = xy[1];
        var type = event.getType();
        if (_view.isShowingPhoto()) {
            // The drag takes the photo down and does nothing more; the
            // rest of it arrives with no start recorded and is ignored.
            _view.hidePhoto();
            _dragY = -1;
            return true;
        }
        if (type == WatchUi.DRAG_TYPE_START) {
            _dragY = y;
            _lastDelta = 0;
            _dragStartX = x;
            _dragStartY = y;
            _dragStartedAt = System.getTimer();
            _dragTravel = 0;
        } else if (type == WatchUi.DRAG_TYPE_CONTINUE) {
            if (_dragY >= 0) {
                _lastDelta = _dragY - y;
                _dragTravel += _lastDelta.abs();
                _view.scrollBy(_lastDelta);
            }
            _dragY = y;
        } else {
            _dragStoppedAt = System.getTimer();
            if (_dragStartY >= 0 && _dragTravel <= TAP_TRAVEL && System.getTimer() - _dragStartedAt <= TAP_MILLIS && System.getTimer() - _tappedAt >= 400) {
                // Barely moved, over quickly: a tap, where it began. The
                // few pixels it scrolled are put back.
                var startX = _dragStartX;
                var startY = _dragStartY;
                System.println("drag-tap " + startX + "," + startY + " travel " + _dragTravel);
                _view.scrollBy(-(startY - y));
                _touchY = -1;
                _dragY = -1;
                _dragStartY = -1;
                return tapped(startX, startY);
            }
            // The finger left moving: let the content run on and ease out.
            if (_lastDelta.abs() > 4) { _view.fling(_lastDelta * 6); }
            _dragY = -1;
            _dragStartY = -1;
        }
        return true;
    }

    function onBack() as Boolean {
        if (_view.isShowingPhoto()) {
            _view.hidePhoto();
            return true;
        }
        if (Custody.isRevoked() && !Custody.isRevokeAcknowledged()) {
            Custody.acknowledgeRevoke();
            _view.reload();
            return true;
        }
        return false;
    }
}

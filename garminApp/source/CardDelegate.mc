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

    function initialize(view as CardView, link as PhoneLink?) {
        BehaviorDelegate.initialize();
        _view = view;
        _link = link;
    }

    // The select key - or, on a touch screen, a tap that came without its
    // coordinates: then the release just before it says where it was, and
    // it is handled as the tap it is.
    function onSelect() as Boolean {
        if (_view.isShowingPhoto()) {
            _view.hidePhoto();
            return true;
        }
        if (_touchY >= 0 && System.getTimer() - _touchAt < TOUCH_MILLIS) {
            var x = _touchX;
            var y = _touchY;
            _touchY = -1;
            return tapped(x, y);
        }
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

    // The finger leaving the screen: remembered for the select that follows.
    function onRelease(event as WatchUi.ClickEvent) as Boolean {
        var xy = event.getCoordinates();
        _touchX = xy[0];
        _touchY = xy[1];
        _touchAt = System.getTimer();
        System.println("release " + _touchX + "," + _touchY);
        return false;
    }

    // A tap at (x, y): the photo if it is there, else the code or the
    // profile by the screen's thirds.
    private function tapped(x as Number, y as Number) as Boolean {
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
        var y = event.getCoordinates()[1];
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
        } else if (type == WatchUi.DRAG_TYPE_CONTINUE) {
            if (_dragY >= 0) {
                _lastDelta = _dragY - y;
                _view.scrollBy(_lastDelta);
            }
            _dragY = y;
        } else {
            // The finger left moving: let the content run on and ease out.
            if (_lastDelta.abs() > 4) { _view.fling(_lastDelta * 6); }
            _dragY = -1;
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

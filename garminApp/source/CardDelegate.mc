import Toybox.Lang;
import Toybox.WatchUi;

// Input.
//
// Tap, the select key and a sideways swipe turn between the code and the
// card. On the card page the finger scrolls the content as it drags, a
// flick carries on past it, and the up and down keys move a page at a
// time, eased; on the code page up and down just turn to the card. The
// menu key (or a long press of up) asks the phone for the card afresh and
// re-states what this watch believes - after a lease has run out with the
// phone back in range, that is what brings the code back. Back on a revoke
// notice puts the notice away; otherwise it leaves the app, as it should.
class CardDelegate extends WatchUi.BehaviorDelegate {

    private var _view as CardView;
    private var _link as PhoneLink?;
    private var _dragY as Number = -1;
    private var _lastDelta as Number = 0;

    function initialize(view as CardView, link as PhoneLink?) {
        BehaviorDelegate.initialize();
        _view = view;
        _link = link;
    }

    function onSelect() as Boolean {
        _view.togglePage();
        return true;
    }

    function onTap(event as WatchUi.ClickEvent) as Boolean {
        _view.togglePage();
        return true;
    }

    function onMenu() as Boolean {
        var link = _link;
        if (link != null) {
            link.requestSnapshot();
            link.checkIn();
        }
        _view.reload();
        return true;
    }

    function onKey(event as WatchUi.KeyEvent) as Boolean {
        var key = event.getKey();
        if (key != WatchUi.KEY_UP && key != WatchUi.KEY_DOWN) {
            // Enter, menu and back reach onSelect, onMenu and onBack.
            return false;
        }
        if (!_view.isCardPage()) {
            _view.togglePage();
        } else {
            _view.fling(key == WatchUi.KEY_DOWN ? _view.pageHeight() : -_view.pageHeight());
        }
        return true;
    }

    function onSwipe(event as WatchUi.SwipeEvent) as Boolean {
        var direction = event.getDirection();
        if (direction == WatchUi.SWIPE_LEFT || direction == WatchUi.SWIPE_RIGHT) {
            _view.togglePage();
            return true;
        }
        if (!_view.isCardPage()) {
            _view.togglePage();
            return true;
        }
        // A flick on the card page: momentum beyond the drag it arrived with.
        _view.fling(direction == WatchUi.SWIPE_UP ? _view.pageHeight() / 2 : -_view.pageHeight() / 2);
        return true;
    }

    function onDrag(event as WatchUi.DragEvent) as Boolean {
        if (!_view.isCardPage()) { return false; }
        var y = event.getCoordinates()[1];
        var type = event.getType();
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
        if (Custody.isRevoked() && !Custody.isRevokeAcknowledged()) {
            Custody.acknowledgeRevoke();
            _view.reload();
            return true;
        }
        return false;
    }
}

import Toybox.Lang;
import Toybox.WatchUi;

// Input. A swipe, the up and down keys and a tap on the screen turn the
// page between the code and the card - the "scroll" a watch has. The select
// key asks the phone for the card afresh and re-states what this watch
// believes, which, after a lease has run out with the phone back in range,
// is what brings the code back. Back on a revoke notice puts the notice
// away; otherwise it leaves the app, as it should.
class CardDelegate extends WatchUi.BehaviorDelegate {

    private var _view as CardView;
    private var _link as PhoneLink?;

    function initialize(view as CardView, link as PhoneLink?) {
        BehaviorDelegate.initialize();
        _view = view;
        _link = link;
    }

    function onSelect() as Boolean {
        var link = _link;
        if (link != null) {
            link.requestSnapshot();
            link.checkIn();
        }
        _view.reload();
        return true;
    }

    function onTap(event as WatchUi.ClickEvent) as Boolean {
        _view.togglePage();
        return true;
    }

    function onNextPage() as Boolean {
        _view.togglePage();
        return true;
    }

    function onPreviousPage() as Boolean {
        _view.togglePage();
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

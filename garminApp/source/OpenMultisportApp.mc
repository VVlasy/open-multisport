import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

// The Garmin watch app: the card on the wrist, over Garmin Connect Mobile.
//
// Same shape as the Apple and Wear OS apps and the same rules - custody
// stamps, a 48-hour lease, the id handed back on reclaim - with one
// difference that drives the design: a Garmin reaches the phone only through
// Garmin Connect Mobile, over a link that is slower and less reliable than
// WatchConnectivity or the Data Layer, and never reaches the server itself.
// So the watch keeps everything it needs in Storage, draws the code from its
// own clock, and only ever needs the phone to renew the lease. See
// docs/WATCH.md, "The id goes with the card", and docs/GARMIN.md.
class OpenMultisportApp extends Application.AppBase {

    private var _link as PhoneLink?;
    private var _view as CardView?;

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state as Dictionary?) as Void {
        _link = new PhoneLink(method(:onCustodyChanged));
        // Every launch is a contact worth recording on the phone, and an id
        // still owed to it is owed again.
        _link.checkIn();
    }

    function onStop(state as Dictionary?) as Void {
        _link = null;
    }

    function getInitialView() as [Views] or [Views, InputDelegates] {
        _view = new CardView();
        return [_view, new CardDelegate(_view, _link)];
    }

    function onCustodyChanged() as Void {
        if (_view != null) { _view.reload(); }
        WatchUi.requestUpdate();
    }
}

function getApp() as OpenMultisportApp {
    return Application.getApp() as OpenMultisportApp;
}

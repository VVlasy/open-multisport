import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

// The Garmin watch app: the card on the wrist, over Garmin Connect Mobile.
//
// Same shape as the Apple Watch and Wear OS apps and the same rules: a mirror
// of the phone's card, stamped instructions applied forward only. A Garmin
// reaches the phone only through Garmin Connect Mobile, over a link that is
// slower and less reliable than WatchConnectivity or the Data Layer, and never
// reaches the internet itself. So the watch keeps everything it needs in
// Storage and draws the code from its own clock, phone or no phone. See
// docs/WATCH.md and docs/GARMIN.md.
// Bumped by hand with each sideload worth telling apart in the log.
const BUILD_TAG = "2026-12-05-mirror1";

class OpenMultisportApp extends Application.AppBase {

    private var _link as PhoneLink?;
    private var _view as CardView?;

    function initialize() {
        AppBase.initialize();
    }

    // Nothing here: onStart runs for the glance too, which loads only what
    // is marked for it, so the link is made when the full app's view is.
    function onStart(state as Dictionary?) as Void {
    }

    // The glance, in the watch's glance loop: where the card is and what is
    // left this period, read straight from Storage.
    function getGlanceView() as [GlanceView] or [GlanceView, GlanceViewDelegate] or Null {
        return [new CardGlance()];
    }

    // The annotation on this and the methods below: the app class is
    // compiled for the glance as well, where the full app's classes are not
    // loaded, and the type checker is told so rather than asked to find them
    // there.
    // A word to the phone: the check-in, which the phone answers with a sync.
    (:typecheck(disableGlanceCheck))
    function pingPhone() as Void {
        var link = _link;
        if (link != null) { link.checkIn(); }
    }

    function onStop(state as Dictionary?) as Void {
        _link = null;
    }

    (:typecheck(disableGlanceCheck))
    function getInitialView() as [Views] or [Views, InputDelegates] {
        // The build, first thing in the log, so a log can be read against
        // the code it came from.
        System.println("open multisport build " + BUILD_TAG);
        Custody.dropRetiredKeys();
        _link = new PhoneLink(method(:onCustodyChanged));
        // Every launch asks the phone for a sync.
        _link.checkIn();
        _view = new CardView();
        return [_view, new CardDelegate(_view, _link)];
    }

    (:typecheck(disableGlanceCheck))
    function onCustodyChanged() as Void {
        if (_view != null) { _view.reload(); }
        WatchUi.requestUpdate();
    }
}

function getApp() as OpenMultisportApp {
    return Application.getApp() as OpenMultisportApp;
}

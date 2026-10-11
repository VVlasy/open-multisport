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
// Bumped by hand with each sideload worth telling apart in the log.
const BUILD_TAG = "2026-10-11-touch6";

class OpenMultisportApp extends Application.AppBase {

    private var _link as PhoneLink?;
    private var _view as CardView?;
    private var _verify as Verify.Check?;

    function initialize() {
        AppBase.initialize();
    }

    // Nothing here: onStart runs for the glance too, which loads only what
    // is marked for it, so the link and the check are made when the full
    // app's view is.
    function onStart(state as Dictionary?) as Void {
    }

    // The glance, in the watch's glance loop: where the card is and what is
    // left this period, read straight from Storage.
    function getGlanceView() as [GlanceView] or [GlanceView, GlanceViewDelegate] or Null {
        return [new CardGlance()];
    }

    // The watch's own check against the server; [force] ignores the
    // interval between checks, for the menu key. The annotation on this and
    // the methods below: the app class is compiled for the glance as well,
    // where the full app's classes are not loaded, and the type checker is
    // told so rather than asked to find them there.
    (:typecheck(disableGlanceCheck))
    function verifyNow(force as Boolean) as Void {
        var check = _verify;
        if (check != null) { check.run(force); }
    }

    // A word to the phone, for the mirror: the check-in, which the phone
    // answers with the sync.
    (:typecheck(disableGlanceCheck))
    function pingPhone() as Void {
        var link = _link;
        if (link != null) { link.checkIn(); }
    }

    function onStop(state as Dictionary?) as Void {
        _link = null;
        _verify = null;
    }

    (:typecheck(disableGlanceCheck))
    function getInitialView() as [Views] or [Views, InputDelegates] {
        // The build, first thing in the log, so a log can be read against
        // the code it came from.
        System.println("open multisport build " + BUILD_TAG);
        _link = new PhoneLink(method(:onCustodyChanged));
        // Every launch is a contact worth recording on the phone, and an id
        // still owed to it is owed again.
        _link.checkIn();
        // And a chance to check the registration ourselves, through the
        // phone's Garmin Connect, if it has been a while.
        _verify = new Verify.Check(method(:onCustodyChanged));
        verifyNow(false);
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

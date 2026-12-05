import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// The glance, in the watch's glance loop: the app's name, and under it where
// the card is and what is left this period. Read straight from Storage, by
// the keys Custody writes (Custody.mc), since a glance has little memory
// and loads only what is marked for it - this class, and the strings with
// the glance scope.
(:glance)
class CardGlance extends WatchUi.GlanceView {

    function initialize() {
        GlanceView.initialize();
    }

    function onUpdate(dc as Dc) as Void {
        var custody = Application.Storage.getValue("custody");
        var card = Application.Storage.getValue("card");
        var left = Application.Storage.getValue("visitsLeft");

        var where;
        if (!(custody instanceof String) || card == null) {
            where = WatchUi.loadResource(Rez.Strings.NoCard) as String;
        } else if ((custody as String).equals("PHONE") || (custody as String).equals("WATCH")) {
            // WATCH: a 1.2-era hand-off not yet overwritten by a sync; the
            // full app reads it as PHONE too.
            where = WatchUi.loadResource(Rez.Strings.CardReady) as String;
        } else {
            where = WatchUi.loadResource(Rez.Strings.CardRemoved) as String;
        }
        if (left instanceof Number && (left as Number) >= 0) {
            where = where + " · " + Lang.format(WatchUi.loadResource(Rez.Strings.LeftThisPeriod) as String, [left]);
        }

        var height = dc.getHeight();
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(0, height / 4, Graphics.FONT_GLANCE, WatchUi.loadResource(Rez.Strings.AppName) as String, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(0, height * 3 / 4, Graphics.FONT_GLANCE, where, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}

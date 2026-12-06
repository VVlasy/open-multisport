import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

// The developer's page, behind the phone's developer mode: what this watch
// holds and when the phone last spoke. The select key asks the phone for a
// sync. English only; it is a tool, not a screen.
class DeveloperView extends WatchUi.View {

    function initialize() {
        View.initialize();
    }

    // A sync now; the page redraws when it lands.
    function test() as Void {
        getApp().pingPhone();
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Dc) as Void {
        var width = dc.getWidth();
        var height = dc.getHeight();
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();

        var lines = [] as Array<String>;
        lines.add("Custody: " + Custody.custody());
        lines.add("Id: " + (Custody.installationId() != null ? "held" : "none") + " · Card: " + (Custody.card() != null ? "yes" : "no"));
        lines.add("Phone: " + (System.getDeviceSettings().phoneConnected ? "connected" : "not connected"));
        var contact = Custody.lastPhoneContact();
        lines.add("Last sync: " + (contact != null ? clockText(contact) : "never"));
        lines.add("Photo: " + (Custody.photo() != null ? "yes" : "no") + " · Art: " + (Custody.art() != null ? "yes" : "no"));
        lines.add("Device: " + Custody.deviceId());
        lines.add("");
        lines.add("START: ask the phone for a sync");

        var font = Graphics.FONT_XTINY;
        var lineHeight = dc.getFontHeight(font) + 1;
        var y = (height - lines.size() * lineHeight) / 2;
        if (y < height / 12) { y = height / 12; }
        for (var i = 0; i < lines.size(); i++) {
            var colour = Graphics.COLOR_LT_GRAY;
            if (i == lines.size() - 1) { colour = Graphics.COLOR_DK_GRAY; }
            dc.setColor(colour, Graphics.COLOR_TRANSPARENT);
            dc.drawText(width / 2, y, font, lines[i], Graphics.TEXT_JUSTIFY_CENTER);
            y += lineHeight;
        }
    }

    // "Tue 14:32", in the watch's clock, for a moment in epoch millis.
    private function clockText(millis as Long) as String {
        var info = Time.Gregorian.info(new Time.Moment((millis / 1000l).toNumber()), Time.FORMAT_MEDIUM);
        return Lang.format("$1$ $2$:$3$", [info.day_of_week, info.hour, info.min.format("%02d")]);
    }
}

// The select key asks for a sync again; back leaves the page.
class DeveloperDelegate extends WatchUi.BehaviorDelegate {
    private var _view as DeveloperView;

    function initialize(view as DeveloperView) {
        BehaviorDelegate.initialize();
        _view = view;
    }

    function onSelect() as Boolean {
        _view.test();
        return true;
    }

    function onTap(event as WatchUi.ClickEvent) as Boolean {
        _view.test();
        return true;
    }

    function onBack() as Boolean {
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        return true;
    }
}

// The menu the menu key opens with developer mode on.
class CardMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var _card as CardDelegate;
    private var _view as CardView;

    function initialize(card as CardDelegate, view as CardView) {
        Menu2InputDelegate.initialize();
        _card = card;
        _view = view;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        if (id == :refresh) {
            _card.refresh();
        } else if (id == :developer) {
            var page = new DeveloperView();
            WatchUi.pushView(page, new DeveloperDelegate(page), WatchUi.SLIDE_UP);
        }
    }

    function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
}

import QtQuick
import QtTest
import "../../qml"

Item {
    id: surface
    width: 400
    height: 240
    property bool compactLayout: false
    property real stageScale: 1
    QtObject {
        id: panel
        property var state: ({resultListHasRows: true, searchListX: 40, searchListY: 50,
                              searchListWidth: 320, searchListHeight: 150, modalOffset: 10})
        property var hits: []
        property string lastAction: ""
        property real distance: 0
        function pointer() {}
        function action(route) { lastAction = route; }
        function wheelInput(x, y, delta, angle) { distance += delta; }
    }
    ResultListInput { stage: surface; inputSurface: surface; backend: panel }
    TestCase {
        name: "ResultListInput"
        when: windowShown
        function init() {
            panel.distance = 0;
            panel.lastAction = "";
            panel.hits = [{x: 150, y: 50, width: 90, height: 72, action: "music:hide-playlist:2:abc"},
                          {x: 150, y: 122, width: 90, height: 72, action: "music:restore-hidden-playlist:abc"},
                          {x: 250, y: 50, width: 90, height: 72, action: "music:result:2:0"}];
        }
        function test_hide() {
            mouseClick(surface, 190, 95);
            compare(panel.lastAction, "music:hide-playlist:2:abc");
        }
        function test_restore() {
            mouseClick(surface, 190, 165);
            compare(panel.lastAction, "music:restore-hidden-playlist:abc");
        }
        function test_open() {
            mouseClick(surface, 280, 95);
            compare(panel.lastAction, "music:result:2:0");
        }
        function test_crossingButtonsDoesNotToggle() {
            mousePress(surface, 280, 95);
            mouseRelease(surface, 190, 95);
            compare(panel.lastAction, "");
        }
        function test_dragDoesNotToggle() {
            mousePress(surface, 190, 95);
            mouseMove(surface, 190, 120);
            mouseRelease(surface, 190, 120);
            verify(panel.distance !== 0);
            compare(panel.lastAction, "");
        }
    }
}

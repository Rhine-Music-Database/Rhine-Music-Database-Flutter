import QtQuick

MouseArea {
    required property Item stage
    required property Item inputSurface
    required property var backend
    // 空列表的登录按钮由下层 Repeater 响应，只有结果行需要拦截拖动。
    visible: !stage.compactLayout && backend.state.resultListHasRows === true
    enabled: visible
    x: backend.state.searchListX || 0
    y: (backend.state.searchListY || 0) + (backend.state.modalOffset || 0)
    width: backend.state.searchListWidth || 0
    height: backend.state.searchListHeight || 0
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    property real dragOriginY: 0
    property real lastDragY: 0
    property bool dragged: false
    property string pressedRoute: ""
    onEntered: backend.pointer("pointerleave", 0, 0)
    onPressed: function (mouse) {
        if (backend.state.closing) {
            return;
        }
        inputSurface.forceActiveFocus();
        pressedRoute = routeAt(mouse.x, mouse.y);
        dragOriginY = mouse.y;
        lastDragY = mouse.y;
        dragged = false;
    }
    onPositionChanged: function (mouse) {
        if (!pressed || backend.state.closing) {
            return;
        }
        if (Math.abs(mouse.y - dragOriginY) > 6) {
            dragged = true;
        }
        if (dragged) {
            // 拖拽距离先换算成窗口像素，再沿用手势层的滚轮换算。
            var p = mapToItem(inputSurface, mouse.x, mouse.y);
            var previous = mapToItem(inputSurface, mouse.x, lastDragY);
            var delta = p.y - previous.y;
            if (delta !== 0) {
                backend.wheelInput(p.x / stage.stageScale, p.y / stage.stageScale, delta, 0);
                lastDragY = mouse.y;
            }
        }
    }
    function routeAt(localX, localY) {
        const px = x + localX;
        const py = (backend.state.searchListY || 0) + localY;
        for (const hit of backend.hits) {
            if (px < hit.x || px >= hit.x + hit.width || py < hit.y || py >= hit.y + hit.height)
                continue;
            const route = hit.action;
            if (route.startsWith("music:result:") || route.startsWith("music:expand:")
                    || route.startsWith("music:search-play:") || route.startsWith("music:search-playlist:")
                    || route.startsWith("music:hide-playlist:") || route.startsWith("music:restore-hidden-playlist:"))
                return route;
        }
        return "";
    }
    onReleased: function (mouse) {
        if (!backend.state.closing && !dragged && pressedRoute && pressedRoute === routeAt(mouse.x, mouse.y))
            backend.action(pressedRoute);
    }
    onWheel: function (wheel) {
        var p = mapToItem(inputSurface, wheel.x, wheel.y);
        backend.wheelInput(p.x / stage.stageScale, p.y / stage.stageScale, wheel.pixelDelta.y, wheel.angleDelta.y);
        wheel.accepted = true;
    }
}

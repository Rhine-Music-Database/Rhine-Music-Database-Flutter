import QtQuick

// 宽屏触摸沿用滚轮路由；竖屏正文、资料库列表与发现卡片栏使用独立的拖动手势。
Item {
    id: root
    required property var stage
    required property var backend
    width: stage.width
    height: stage.height

    // Android OEM 兜底：某些系统能收到顶部边缘手势，却不把隐藏的
    // 状态栏标记为 transient-visible。只处理顶部窄带，系统栏随后自动回隐。
    Item {
        visible: Qt.platform.os === "android"
        width: root.width
        height: Math.min(root.height, 24 * root.stage.stageScale)

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton
            property real originY: 0
            property bool revealed: false

            onPressed: function (mouse) {
                originY = mouse.y;
                revealed = false;
            }
            onPositionChanged: function (mouse) {
                if (!revealed && mouse.y - originY > 8 * root.stage.stageScale) {
                    revealed = true;
                    root.backend.revealSystemBars();
                }
            }
            onReleased: revealed = false
            onCanceled: revealed = false
        }
    }

    function discoverGroupAt(stageX, stageY) {
        const zones = root.backend.state.discoverSwipeZones || [];
        for (let index = zones.length - 1; index >= 0; --index) {
            const zone = zones[index];
            const area = root.stage.hitArea(zone);
            if (stageX >= area.x && stageX <= area.x + area.width && stageY >= area.y && stageY <= area.y + area.height) {
                return zone.group || "";
            }
        }
        return "";
    }

    // 宽屏列表不依赖文字命中的 MouseArea。手势层先等待 8px 阈值，
    // 越过阈值后从点击目标手中接管事件；纯点击仍由下方按钮在释放时执行。
    // 高度止于播放条，使进度条和音量条的拖动不被列表滚动抢走。
    Item {
        id: wideScrollSurface
        width: root.width
        readonly property var player: root.backend.state.playerBounds
        height: root.stage.compactLayout ? 0 :
            (player ? Math.max(0, player.y * root.stage.stageScale) : root.height)

        DragHandler {
            target: null
            acceptedDevices: PointerDevice.TouchScreen
            grabPermissions: PointerHandler.CanTakeOverFromAnything
            dragThreshold: 8
            enabled: !tuningInput.track && !root.stage.compactLayout && !root.backend.state.viewer &&
                     !root.backend.state.archiveTrackList &&
                     !root.backend.state.archiveOverviewSelection &&
                     (!root.stage.ios || root.backend.state.archiveTrackList ||
                      !!root.backend.state.modal || root.backend.state.mode === "detail")
            xAxis.enabled: false
            property real previousY: 0
            onActiveChanged: previousY = 0
            onTranslationChanged: {
                if (active) {
                    const delta = translation.y - previousY;
                    previousY = translation.y;
                    root.backend.wheelInput(centroid.scenePosition.x / root.stage.stageScale,
                        centroid.scenePosition.y / root.stage.stageScale,
                        delta / root.stage.stageScale, 0);
                }
            }
        }
    }

    // 孤星曲目的文字热区同样会先收到按压。给整列一个稳定视口，
    // 点击在释放时执行，垂直拖动改走现有滚轮选曲语义。
    MouseArea {
        id: archiveTrackScrollInput
        objectName: "archiveTrackScrollInput"
        readonly property var region: root.backend.state.archiveTrackScrollRect
        visible: !!region && !root.backend.state.closing && !root.backend.state.viewer
        x: region ? region.x * root.stage.stageScale : 0
        y: region ? region.y * root.stage.stageScale : 0
        width: region ? region.width * root.stage.stageScale : 0
        height: region ? region.height * root.stage.stageScale : 0
        acceptedButtons: Qt.LeftButton
        preventStealing: true
        property bool gestureActive: false
        property bool dragged: false
        property real originY: 0
        property real previousY: 0
        property real accumulatedY: 0
        readonly property real stepDistance: 88 * root.stage.stageScale
        property string pressedAction: ""

        function actionAt(mouseX, mouseY) {
            const stageX = (x + mouseX) / root.stage.stageScale;
            const stageY = (y + mouseY) / root.stage.stageScale;
            for (let index = root.backend.hits.length - 1; index >= 0; --index) {
                const hit = root.backend.hits[index];
                if (stageX >= hit.x && stageX <= hit.x + hit.width &&
                    stageY >= hit.y && stageY <= hit.y + hit.height) {
                    return hit.action;
                }
            }
            return "";
        }

        onPressed: function (mouse) {
            root.stage.focusInputLayer();
            gestureActive = true;
            dragged = false;
            originY = mouse.y;
            previousY = mouse.y;
            accumulatedY = 0;
            pressedAction = actionAt(mouse.x, mouse.y);
        }
        onPositionChanged: function (mouse) {
            if (!gestureActive || !pressed) {
                return;
            }
            if (!dragged && Math.abs(mouse.y - originY) <= 6) {
                return;
            }
            dragged = true;
            pressedAction = "";
            const delta = mouse.y - previousY;
            previousY = mouse.y;
            if (delta === 0) {
                return;
            }
            accumulatedY += delta;
            const steps = Math.trunc(Math.abs(accumulatedY) / stepDistance);
            if (steps > 0) {
                const keyName = accumulatedY < 0 ? "ArrowDown" : "ArrowUp";
                for (let index = 0; index < steps; ++index) {
                    root.backend.key(keyName, false);
                }
                accumulatedY += steps * stepDistance * (accumulatedY < 0 ? 1 : -1);
            }
        }
        onReleased: {
            if (!gestureActive) {
                return;
            }
            const action = pressedAction;
            const wasDragging = dragged;
            gestureActive = false;
            dragged = false;
            pressedAction = "";
            if (!wasDragging && action !== "") {
                root.backend.action(action);
            }
        }
        onCanceled: {
            gestureActive = false;
            dragged = false;
            pressedAction = "";
        }
        onWheel: function (wheel) {
            root.backend.wheelInput((x + wheel.x) / root.stage.stageScale,
                (y + wheel.y) / root.stage.stageScale, wheel.pixelDelta.y, wheel.angleDelta.y);
            wheel.accepted = true;
        }
    }

    // 设置正文以稳定输入面接收点按和拖动，滚动过程中行重建也不会改变按压目标。
    MouseArea {
        id: settingsInput
        objectName: "settingsScrollInput"
        readonly property var region: root.backend.state.settingsScrollRect
        visible: !!region && !root.backend.state.closing && !root.backend.state.viewer
        x: region ? region.x * root.stage.stageScale : 0
        y: region ? region.y * root.stage.stageScale : 0
        width: region ? region.width * root.stage.stageScale : 0
        height: region ? region.height * root.stage.stageScale : 0
        acceptedButtons: Qt.LeftButton
        preventStealing: true
        property bool gestureActive: false
        property bool dragged: false
        property real originY: 0
        property real previousY: 0
        property real velocity: 0
        property real lastMoveMs: 0
        property string pressedAction: ""

        function actionAt(mouseX, mouseY) {
            const stageX = (x + mouseX) / root.stage.stageScale;
            const stageY = (y + mouseY) / root.stage.stageScale;
            const hits = root.backend.hits;
            for (let index = hits.length - 1; index >= 0; --index) {
                const hit = hits[index];
                if (stageX >= hit.x && stageX <= hit.x + hit.width &&
                    stageY >= hit.y && stageY <= hit.y + hit.height) {
                    return hit.action;
                }
            }
            return "";
        }

        function finishGesture(released) {
            if (!gestureActive) {
                return;
            }
            const action = pressedAction;
            const wasDragging = dragged;
            gestureActive = false;
            dragged = false;
            pressedAction = "";
            if (!released) {
                return;
            }
            if (!wasDragging && action !== "") {
                root.backend.action(action);
            } else if (wasDragging && Date.now() - lastMoveMs <= 90) {
                root.backend.flickSettings(velocity);
            }
        }

        onPressed: function (mouse) {
            root.stage.focusInputLayer();
            const stoppedFlick = root.backend.stopSettingsFlick();
            gestureActive = true;
            dragged = false;
            originY = mouse.y;
            previousY = mouse.y;
            velocity = 0;
            lastMoveMs = Date.now();
            pressedAction = stoppedFlick ? "" : actionAt(mouse.x, mouse.y);
        }
        onPositionChanged: function (mouse) {
            if (!gestureActive || !pressed) {
                return;
            }
            if (!dragged && Math.abs(mouse.y - originY) <= 6) {
                return;
            }
            dragged = true;
            pressedAction = "";
            const delta = mouse.y - previousY;
            previousY = mouse.y;
            if (delta === 0) {
                return;
            }
            const now = Date.now();
            const elapsed = Math.max(8, now - lastMoveMs);
            const distance = -delta / root.stage.stageScale;
            const sample = distance * 1000 / elapsed;
            velocity = sample * velocity <= 0 || elapsed > 90 ? sample : .65 * sample + .35 * velocity;
            lastMoveMs = now;
            root.backend.dragSettings(distance);
        }
        onReleased: finishGesture(true)
        onCanceled: finishGesture(false)
        onVisibleChanged: {
            if (!visible) {
                finishGesture(false);
            }
        }
        onWheel: function (wheel) {
            root.backend.wheelInput((x + wheel.x) / root.stage.stageScale,
                (y + wheel.y) / root.stage.stageScale, wheel.pixelDelta.y, wheel.angleDelta.y);
            wheel.accepted = true;
        }
    }

    // 设置重绘会替换 Repeater 子项。整次手势由稳定的输入面持有，越界也不切换滑轨。
    MouseArea {
        id: tuningInput
        anchors.fill: parent
        visible: root.backend.state.modal === "tuning" && !root.backend.state.closing &&
            !root.backend.state.viewer && root.backend.hits.some(hit => hit.tuningTrack === true)
        onWidthChanged: track = null
        onHeightChanged: track = null
        onVisibleChanged: track = null
        preventStealing: true
        property var track: null
        property point origin
        property real lastY
        property string axis: ""
        property string lastAction: ""

        function adjust(px) {
            const fraction = Math.max(0, Math.min(1, (px / root.stage.stageScale - track.x) / track.width));
            const steps = (track.maximum - track.minimum) / track.step;
            const value = track.minimum + Math.round(fraction * steps) * track.step;
            const action = track.action.slice(0, track.action.lastIndexOf(":") + 1) + value;
            if (action !== lastAction) {
                lastAction = action;
                root.backend.action(action);
            }
        }

        onPressed: function(mouse) {
            const x = mouse.x / root.stage.stageScale;
            const y = mouse.y / root.stage.stageScale;
            const hits = root.backend.hits;
            for (let i = hits.length - 1; i >= 0; --i) {
                const hit = hits[i];
                if (x < hit.x || x > hit.x + hit.width || y < hit.y || y > hit.y + hit.height)
                    continue;
                if (!hit.tuningTrack)
                    break;
                root.stage.focusInputLayer();
                root.backend.stopSettingsFlick();
                track = hit;
                origin = Qt.point(mouse.x, mouse.y);
                lastY = mouse.y;
                lastAction = "";
                axis = "";
                return;
            }
            mouse.accepted = false;
        }
        onPositionChanged: function(mouse) {
            if (!track)
                return;
            if (!axis) {
                const dx = Math.abs(mouse.x - origin.x);
                const dy = Math.abs(mouse.y - origin.y);
                if (Math.max(dx, dy) < 5)
                    return;
                axis = dx > dy ? "x" : "y";
            }
            if (axis === "x")
                adjust(mouse.x);
            else if (root.stage.compactLayout)
                root.backend.dragSettings((lastY - mouse.y) / root.stage.stageScale);
            else
                root.backend.wheelInput(origin.x / root.stage.stageScale, origin.y / root.stage.stageScale,
                    (mouse.y - lastY) / root.stage.stageScale, 0);
            lastY = mouse.y;
        }
        onReleased: function(mouse) {
            if (track && axis !== "y")
                adjust(mouse.x);
            track = null;
        }
        onCanceled: track = null
    }

    // 在稳定的输入面上区分点击与拖动，内容重绘时仍保留原来的手势目标。
    MouseArea {
        id: compactScrollInput
        objectName: "compactScrollInput"
        readonly property bool archive: root.backend.state.mode === "archive" && !root.backend.state.modal &&
            !root.backend.state.lyricsMode && !root.backend.state.commentsMode
        readonly property bool discover: root.backend.state.modal === "discover"
        readonly property var region: root.backend.state.compactScrollRect
        readonly property string gestureScope: [root.backend.state.modal, root.backend.state.mode,
            root.backend.state.lyricsMode, root.backend.state.commentsMode, root.backend.state.archiveOverviewActive,
            root.width, root.height].join(":")
        visible: root.stage.compactLayout && !root.backend.state.closing && !root.backend.state.viewer &&
            (archive || !!region) && height > 0
        x: region ? region.x * root.stage.stageScale : 0
        y: (archive ? (root.backend.state.archiveListY || 0) : (region ? region.y : 0)) * root.stage.stageScale
        width: region ? region.width * root.stage.stageScale : root.width
        height: archive
            ? Math.max(0, ((root.backend.state.playerBounds || {}).y || 0) * root.stage.stageScale - y)
            : (region ? region.height * root.stage.stageScale : 0)
        acceptedButtons: Qt.LeftButton
        preventStealing: true
        hoverEnabled: true
        cursorShape: discover || hoverAction !== "" ? Qt.PointingHandCursor : Qt.ArrowCursor
        readonly property var player: root.backend.state.playerBounds
        readonly property real playerTop: player ? player.y * root.stage.stageScale : root.height

        property bool gestureActive: false
        property bool archiveGesture: false
        property real originX: 0
        property real originY: 0
        property real previousX: 0
        property real previousY: 0
        property real velocity: 0
        property real lastMoveMs: 0
        property string axisLock: ""
        property string scrollGroup: ""
        property string pressedAction: ""
        property string hoverAction: ""
        property bool outsideTolerance: false

        function actionAt(mouseX, mouseY) {
            const stageX = (x + mouseX) / root.stage.stageScale;
            const stageY = (y + mouseY) / root.stage.stageScale;
            const hits = root.backend.hits;
            for (let index = hits.length - 1; index >= 0; --index) {
                const hit = hits[index];
                if (stageX >= hit.x && stageX <= hit.x + hit.width &&
                    stageY >= hit.y && stageY <= hit.y + hit.height) {
                    return hit.action;
                }
            }
            return "";
        }

        function finishGesture(released, mouseX, mouseY) {
            if (!gestureActive) {
                return;
            }
            gestureActive = false;
            const action = pressedAction;
            pressedAction = "";
            if (archiveGesture) {
                root.backend.action("mobile:archive-release");
            }
            if (!released) {
                return;
            }
            if (axisLock === "" && action !== "") {
                root.backend.action(action);
            } else if (axisLock === "" && action === "" && !outsideTolerance &&
                       Math.hypot(mouseX - originX, mouseY - originY) <= 6 &&
                       root.backend.state.lyricsMode && !root.backend.state.modal) {
                root.backend.action("mobile:lyrics-reveal");
            } else if (axisLock !== "" && Date.now() - lastMoveMs <= 90) {
                root.backend.flickCompactScroll(velocity, axisLock === "x" ? scrollGroup : "");
            }
        }

        onPressed: function (mouse) {
            root.stage.focusInputLayer();
            const globalY = y + mouse.y;
            // 播放条上缘 30 个舞台单位仍属于页面；更低区域交给宿主播放条本身。
            if (!archive && globalY >= playerTop + 30 * root.stage.stageScale) {
                mouse.accepted = false;
                return;
            }
            const stoppedFlick = root.backend.stopCompactFlick();
            gestureActive = true;
            archiveGesture = archive;
            originX = mouse.x;
            originY = mouse.y;
            previousX = mouse.x;
            previousY = mouse.y;
            velocity = 0;
            lastMoveMs = Date.now();
            axisLock = "";
            outsideTolerance = false;
            scrollGroup = discover ? root.discoverGroupAt((x + mouse.x) / root.stage.stageScale,
                (y + mouse.y) / root.stage.stageScale) : "";
            pressedAction = stoppedFlick ? "" : actionAt(mouse.x, mouse.y);
            if (archiveGesture) {
                root.backend.pointer("pointercancel", 0, 0);
                root.backend.action("mobile:archive-begin");
            }
        }

        onPositionChanged: function (mouse) {
            if (!gestureActive) {
                hoverAction = actionAt(mouse.x, mouse.y);
                return;
            }
            if (axisLock === "") {
                const dx = Math.abs(mouse.x - originX);
                const dy = Math.abs(mouse.y - originY);
                if (dx > 6 || dy > 6) {
                    outsideTolerance = true;
                }
                if (dx > 6) {
                    pressedAction = "";
                }
                if ((discover ? Math.max(dx, dy) : dy) <= 6) {
                    return;
                }
                axisLock = dx > dy && scrollGroup !== "" ? "x" : "y";
            }
            const horizontal = axisLock === "x";
            const delta = horizontal ? mouse.x - previousX : mouse.y - previousY;
            previousX = mouse.x;
            previousY = mouse.y;
            if (delta === 0) {
                return;
            }
            const distance = -delta / root.stage.stageScale;
            const now = Date.now();
            const elapsed = Math.max(8, now - lastMoveMs);
            const sample = distance * 1000 / elapsed;
            // 反向拖动立即采用新方向；连续同向采样对短时抖动做平滑。
            velocity = sample * velocity <= 0 || elapsed > 90 ? sample : .65 * sample + .35 * velocity;
            lastMoveMs = now;
            root.backend.dragCompactScroll(distance, horizontal ? scrollGroup : "");
        }

        onReleased: function (mouse) { finishGesture(visible, mouse.x, mouse.y); }
        onCanceled: finishGesture(false)
        onExited: hoverAction = ""
        onGestureScopeChanged: finishGesture(false)
        onVisibleChanged: {
            if (!visible) {
                finishGesture(false);
            }
        }
        onWheel: function (wheel) {
            const stageX = (x + wheel.x) / root.stage.stageScale;
            const stageY = (y + wheel.y) / root.stage.stageScale;
            const group = discover ? root.discoverGroupAt(stageX, stageY) : "";
            const dx = wheel.pixelDelta.x || wheel.angleDelta.x / 8;
            const dy = wheel.pixelDelta.y || wheel.angleDelta.y / 8;
            if (group !== "" && Math.abs(dx) > Math.abs(dy)) {
                root.backend.dragCompactScroll(-dx / root.stage.stageScale, group);
            } else {
                root.backend.wheelInput(stageX, stageY, wheel.pixelDelta.y, wheel.angleDelta.y);
            }
            wheel.accepted = true;
        }
    }

    // 歌词和评论的页头下拉保留原来的独立手势。
    MouseArea {
        visible: root.stage.compactLayout && (root.backend.state.lyricsMode || root.backend.state.commentsMode) && !root.backend.state.modal
        y: 60 * root.stage.stageScale * (root.backend.state.compactUnit || 1)
        width: root.width
        height: 96 * root.stage.stageScale * (root.backend.state.compactUnit || 1)
        preventStealing: true
        property real originY: 0
        property bool moved: false
        property string tapAction: ""
        onPressed: function (mouse) {
            root.backend.stopCompactFlick();
            originY = mouse.y;
            moved = false;
            tapAction = "";
            const px = mouse.x / root.stage.stageScale;
            const py = (y + mouse.y) / root.stage.stageScale;
            // 与 QML 控件的堆叠顺序一致，优先处理后绘制的行内按钮。
            for (let index = root.backend.hits.length - 1; index >= 0; --index) {
                const hit = root.backend.hits[index];
                if (px >= hit.x && px <= hit.x + hit.width && py >= hit.y && py <= hit.y + hit.height) {
                    tapAction = hit.action;
                    break;
                }
            }
        }
        onPositionChanged: function (mouse) {
            if (!pressed || (!moved && Math.abs(mouse.y - originY) < 6)) {
                return;
            }
            moved = true;
            const prefix = root.backend.state.commentsMode ? "mobile:comments-drag:" : "mobile:lyrics-drag:";
            root.backend.action(prefix + Math.max(0, mouse.y - originY) / root.stage.stageScale);
        }
        onReleased: {
            if (moved) {
                root.backend.action(root.backend.state.commentsMode ? "mobile:comments-release" : "mobile:lyrics-release");
            } else if (tapAction) {
                root.backend.action(tapAction);
            } else if (root.backend.state.lyricsMode) {
                root.backend.action("mobile:lyrics-reveal");
            }
        }
        onCanceled: {
            root.backend.action(root.backend.state.commentsMode ? "mobile:comments-drag:0" : "mobile:lyrics-drag:0");
            root.backend.action(root.backend.state.commentsMode ? "mobile:comments-release" : "mobile:lyrics-release");
        }
    }
}

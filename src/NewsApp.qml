import QtQuick 2.15

// =============================================================================
// NewsApp.qml — Minimal Daily Front-Page Reader for reMarkable Paper Pro
//
// Native touch gestures:
//   - Two-finger pinch to zoom (1.0x .. 4.0x) anchored under your fingers
//   - Single-finger drag/pan in all directions when zoomed in
//   - Double-tap anywhere to zoom in (2.2x at tap point) or reset to Fit (1.0x)
//   - Single-tap to toggle distraction-free full-screen mode
//   - Top bar quick presets: Fit / Width / - / + zoom controls
// =============================================================================
Item {
    id: root
    anchors.fill: parent
    visible: false
    // Stay below xochitl VirtualKeyboard (z: 10000)
    z: 5000

    // Theme tokens matching CalendarApp.qml (Gallery 3 Matte E-Ink)
    readonly property color colPaper: "#FAF9F6"
    readonly property color colWhite: "#FFFFFF"
    readonly property color colInk: "#000000"
    readonly property color colInkSub: "#45433E"
    readonly property color colInkMuted: "#76736B"
    readonly property color colBorder: "#CFCBC2"
    readonly property color colPillBg: "#EDEAE2"
    readonly property color colSapphire: "#0052CC"

    readonly property string dataDir: "file:///home/root/.local/share/remarkable_news"

    property string activePaper: "nyt"      // "nyt" | "wp"
    property bool chromeHidden: false
    property double cacheBust: 0

    // Zoom state (1.0 = Fit entire page inside viewport)
    property real zoomScale: 1.0
    readonly property real minZoom: 1.0
    readonly property real maxZoom: 4.0

    // Base fitted dimensions of the current page image inside the viewport
    readonly property real imgAspect: (pageImage.sourceSize.width > 0 && pageImage.sourceSize.height > 0)
                                      ? (pageImage.sourceSize.width / pageImage.sourceSize.height)
                                      : 0.6
    readonly property real viewAspect: (viewport.height > 0) ? (viewport.width / viewport.height) : 0.75
    readonly property real baseWidth: (imgAspect > viewAspect)
                                      ? viewport.width
                                      : (viewport.height * imgAspect)
    readonly property real baseHeight: (imgAspect > viewAspect)
                                       ? (viewport.width / imgAspect)
                                       : viewport.height

    // Scale needed to make the page fill the full viewport width
    readonly property real fitWidthScale: (baseWidth > 0)
                                          ? Math.max(1.0, Math.min(maxZoom, viewport.width / baseWidth))
                                          : 1.0

    // Parsed state.json metadata
    property string editionUSDate: ""
    property string syncedAtIST: ""
    property string nytEditionDate: ""
    property string wpEditionDate: ""
    property bool nytOk: false
    property bool wpOk: false

    signal closed()

    function openNews() {
        cacheBust = Date.now();
        chromeHidden = false;
        resetZoom();
        loadState();
        visible = true;
        root.forceActiveFocus();
    }

    function closeNews() {
        visible = false;
        chromeHidden = false;
        resetZoom();
        closed();
    }

    function selectPaper(paper) {
        if (activePaper === paper) return;
        activePaper = paper;
        resetZoom();
    }

    function resetZoom() {
        zoomScale = 1.0;
        flick.contentX = 0;
        flick.contentY = 0;
    }

    function zoomToFitWidth() {
        zoomScale = fitWidthScale;
        flick.contentX = 0;
        flick.contentY = 0;
    }

    function zoomAtPoint(newScale, viewX, viewY) {
        var clamped = Math.max(minZoom, Math.min(maxZoom, newScale));
        var oldScale = zoomScale;
        if (Math.abs(clamped - oldScale) < 0.001) return;

        var oldOffX = Math.max(0, (flick.width - baseWidth * oldScale) / 2);
        var oldOffY = Math.max(0, (flick.height - baseHeight * oldScale) / 2);
        var imgX = (flick.contentX + viewX - oldOffX) / oldScale;
        var imgY = (flick.contentY + viewY - oldOffY) / oldScale;

        zoomScale = clamped;

        var newOffX = Math.max(0, (flick.width - baseWidth * clamped) / 2);
        var newOffY = Math.max(0, (flick.height - baseHeight * clamped) / 2);
        var maxX = Math.max(0, flick.contentWidth - flick.width);
        var maxY = Math.max(0, flick.contentHeight - flick.height);
        flick.contentX = Math.max(0, Math.min(maxX, imgX * clamped + newOffX - viewX));
        flick.contentY = Math.max(0, Math.min(maxY, imgY * clamped + newOffY - viewY));
    }

    function currentImageUrl() {
        if (!root.visible) return "";
        var fname = (activePaper === "nyt") ? "nyt.png" : "wp.png";
        return dataDir + "/" + fname + "?t=" + cacheBust;
    }

    function formatDisplayDate(iso) {
        if (!iso || iso.length < 10) return "";
        var months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
        var parts = iso.split("-");
        if (parts.length !== 3) return iso;
        var m = parseInt(parts[1], 10) - 1;
        var d = parseInt(parts[2], 10);
        if (m < 0 || m > 11 || isNaN(d)) return iso;
        return months[m] + " " + d + ", " + parts[0] + " · US";
    }

    function activeEditionLabel() {
        var iso = (activePaper === "nyt" && nytEditionDate) ? nytEditionDate
                : (activePaper === "wp" && wpEditionDate) ? wpEditionDate
                : editionUSDate;
        return iso ? formatDisplayDate(iso) : "Daily Edition";
    }

    function loadState() {
        try {
            var xhr = new XMLHttpRequest();
            xhr.open("GET", dataDir + "/state.json?t=" + Date.now(), true);
            xhr.onreadystatechange = function() {
                if (xhr.readyState === XMLHttpRequest.DONE) {
                    if (xhr.responseText && xhr.responseText.length > 2) {
                        try {
                            var obj = JSON.parse(xhr.responseText);
                            editionUSDate = obj.edition_us_date || "";
                            syncedAtIST = obj.synced_at_ist || "";
                            nytEditionDate = obj.nyt_edition_date || "";
                            wpEditionDate = obj.wp_edition_date || "";
                            nytOk = !!obj.nyt_ok;
                            wpOk = !!obj.wp_ok;
                        } catch (pe) {
                            console.log("[rmNews] Failed to parse state.json: " + pe);
                        }
                    }
                }
            };
            xhr.send();
        } catch (e) {
            console.log("[rmNews] Failed to read state.json: " + e);
        }
    }

    // Debounce single-tap vs double-tap so double-tap zooms cleanly without toggling bars
    Timer {
        id: singleTapTimer
        interval: 230
        repeat: false
        onTriggered: root.chromeHidden = !root.chromeHidden
    }

    // Solid E-Ink backdrop + pointer blocker so touches never leak to xochitl underneath
    Rectangle {
        anchors.fill: parent
        color: root.colPaper
        MouseArea {
            anchors.fill: parent
            onClicked: {}
        }
    }

    // -------------------------------------------------------------------------
    // Top Control Bar (Single Row — Hidden in Full-Screen Mode)
    // -------------------------------------------------------------------------
    Rectangle {
        id: topBar
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: root.chromeHidden ? 0 : 88
        visible: !root.chromeHidden
        color: root.colPaper
        z: 10

        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: 2
            color: root.colBorder
        }

        // Left: NYT | Washington Post segmented pill switcher
        Rectangle {
            id: switcherPill
            anchors.left: parent.left
            anchors.leftMargin: 28
            anchors.verticalCenter: parent.verticalCenter
            height: 58
            width: nytBtn.width + wpBtn.width + 12
            radius: 14
            color: root.colPillBg
            border.color: root.colBorder
            border.width: 2

            Row {
                anchors.centerIn: parent
                spacing: 4

                Rectangle {
                    id: nytBtn
                    width: 120
                    height: 48
                    radius: 10
                    color: root.activePaper === "nyt" ? root.colInk : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "NYT"
                        font.pixelSize: 24
                        font.bold: root.activePaper === "nyt"
                        color: root.activePaper === "nyt" ? root.colWhite : root.colInkSub
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.selectPaper("nyt")
                    }
                }

                Rectangle {
                    id: wpBtn
                    width: 244
                    height: 48
                    radius: 10
                    color: root.activePaper === "wp" ? root.colInk : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "Washington Post"
                        font.pixelSize: 24
                        font.bold: root.activePaper === "wp"
                        color: root.activePaper === "wp" ? root.colWhite : root.colInkSub
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.selectPaper("wp")
                    }
                }
            }
        }

        // Center: US Print Edition Date
        Text {
            anchors.centerIn: parent
            anchors.horizontalCenterOffset: 20
            text: root.activeEditionLabel()
            font.pixelSize: 23
            font.weight: Font.Medium
            color: root.colInkSub
            visible: root.width >= 1150
        }

        // Right: Zoom controls (- / Fit or % / + / Width) + Close
        Row {
            anchors.right: parent.right
            anchors.rightMargin: 28
            anchors.verticalCenter: parent.verticalCenter
            spacing: 10

            // Zoom Out (-)
            Rectangle {
                width: 52
                height: 56
                radius: 12
                color: root.colWhite
                border.color: root.colBorder
                border.width: 2
                opacity: root.zoomScale > root.minZoom + 0.02 ? 1.0 : 0.45

                Text {
                    anchors.centerIn: parent
                    text: "−"
                    font.pixelSize: 28
                    font.bold: true
                    color: root.colInk
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: root.zoomAtPoint(root.zoomScale - 0.5, viewport.width / 2, viewport.height / 2)
                }
            }

            // Zoom Reset / Fit / Width toggle button
            Rectangle {
                width: 118
                height: 56
                radius: 12
                color: root.zoomScale > 1.02 ? root.colSapphire : root.colWhite
                border.color: root.zoomScale > 1.02 ? root.colSapphire : root.colBorder
                border.width: 2

                Text {
                    anchors.centerIn: parent
                    text: root.zoomScale > 1.02 ? (Math.round(root.zoomScale * 100) + "%") : "Width"
                    font.pixelSize: 22
                    font.bold: true
                    color: root.zoomScale > 1.02 ? root.colWhite : root.colInk
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        if (root.zoomScale > 1.02) {
                            root.resetZoom();
                        } else {
                            root.zoomToFitWidth();
                        }
                    }
                }
            }

            // Zoom In (+)
            Rectangle {
                width: 52
                height: 56
                radius: 12
                color: root.colWhite
                border.color: root.colBorder
                border.width: 2
                opacity: root.zoomScale < root.maxZoom - 0.02 ? 1.0 : 0.45

                Text {
                    anchors.centerIn: parent
                    text: "+"
                    font.pixelSize: 28
                    font.bold: true
                    color: root.colInk
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: root.zoomAtPoint(root.zoomScale + 0.5, viewport.width / 2, viewport.height / 2)
                }
            }

            // Close (X)
            Rectangle {
                width: 58
                height: 56
                radius: 12
                color: root.colWhite
                border.color: root.colBorder
                border.width: 2

                Text {
                    anchors.centerIn: parent
                    text: "✕"
                    font.pixelSize: 26
                    font.bold: true
                    color: root.colInk
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: root.closeNews()
                }
            }
        }
    }

    // -------------------------------------------------------------------------
    // Main Newspaper Viewport (Native Pinch-to-Zoom + 1-Finger Pan + Double-Tap)
    // -------------------------------------------------------------------------
    Item {
        id: viewport
        anchors.top: topBar.bottom
        anchors.bottom: bottomBar.top
        anchors.left: parent.left
        anchors.right: parent.right
        clip: true

        Flickable {
            id: flick
            anchors.fill: parent
            clip: true
            interactive: !pinchHandler.active
            flickableDirection: Flickable.HorizontalAndVerticalFlick
            boundsBehavior: Flickable.StopAtBounds
            flickDeceleration: 3000
            maximumFlickVelocity: 2500

            contentWidth: Math.max(width, root.baseWidth * root.zoomScale)
            contentHeight: Math.max(height, root.baseHeight * root.zoomScale)

            // Full-resolution page image centered inside Flickable contentItem
            Image {
                id: pageImage
                width: root.baseWidth * root.zoomScale
                height: root.baseHeight * root.zoomScale
                x: Math.max(0, (flick.width - width) / 2)
                y: Math.max(0, (flick.height - height) / 2)
                visible: status === Image.Ready
                source: root.currentImageUrl()
                fillMode: Image.Stretch
                smooth: true
                mipmap: true
                cache: false
                asynchronous: true
            }
        }

        // Two-finger Pinch-to-Zoom + Two-finger Pan (anchored under fingers)
        PinchHandler {
            id: pinchHandler
            target: null
            minimumPointCount: 2
            maximumPointCount: 2
            minimumScale: 0.25
            maximumScale: 4.0

            property real startScale: 1.0
            property real startContentX: 0
            property real startContentY: 0
            property real startImgX: 0
            property real startImgY: 0

            onActiveChanged: {
                if (active) {
                    singleTapTimer.stop();
                    startScale = root.zoomScale;
                    startContentX = flick.contentX;
                    startContentY = flick.contentY;
                    var startOffX = Math.max(0, (flick.width - root.baseWidth * startScale) / 2);
                    var startOffY = Math.max(0, (flick.height - root.baseHeight * startScale) / 2);
                    startImgX = (startContentX + centroid.position.x - startOffX) / startScale;
                    startImgY = (startContentY + centroid.position.y - startOffY) / startScale;
                } else {
                    flick.returnToBounds();
                }
            }

            onActiveScaleChanged: {
                if (!active) return;
                var newScale = Math.max(root.minZoom, Math.min(root.maxZoom, startScale * activeScale));
                root.zoomScale = newScale;

                var newOffX = Math.max(0, (flick.width - root.baseWidth * newScale) / 2);
                var newOffY = Math.max(0, (flick.height - root.baseHeight * newScale) / 2);
                var maxX = Math.max(0, flick.contentWidth - flick.width);
                var maxY = Math.max(0, flick.contentHeight - flick.height);
                flick.contentX = Math.max(0, Math.min(maxX, startImgX * newScale + newOffX - centroid.position.x));
                flick.contentY = Math.max(0, Math.min(maxY, startImgY * newScale + newOffY - centroid.position.y));
            }
        }

        // Single-tap (toggle full-screen) & Double-tap (zoom in to 2.2x / reset to 1.0x)
        TapHandler {
            id: tapHandler
            acceptedButtons: Qt.LeftButton
            gesturePolicy: TapHandler.ReleaseWithinBounds

            onTapped: function(eventPoint, button) {
                if (tapCount === 2) {
                    singleTapTimer.stop();
                    if (root.zoomScale > 1.15) {
                        root.resetZoom();
                    } else {
                        root.zoomAtPoint(2.2, eventPoint.position.x, eventPoint.position.y);
                    }
                } else if (tapCount === 1) {
                    singleTapTimer.restart();
                }
            }
        }

        // Loading / Empty state when paper hasn't been synced yet
        Column {
            anchors.centerIn: parent
            spacing: 18
            visible: pageImage.status !== Image.Ready

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: pageImage.status === Image.Loading
                    ? "Loading front page..."
                    : (root.activePaper === "nyt" ? "New York Times" : "Washington Post") + " not yet downloaded"
                font.pixelSize: 30
                font.bold: true
                color: root.colInk
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Front pages sync once daily at 8:00 AM IST\n(or automatically the next time Wi-Fi turns on)."
                horizontalAlignment: Text.AlignHCenter
                font.pixelSize: 22
                color: root.colInkMuted
            }
        }
    }

    // -------------------------------------------------------------------------
    // Bottom Status Strip (Hidden in Full-Screen Mode)
    // -------------------------------------------------------------------------
    Rectangle {
        id: bottomBar
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: root.chromeHidden ? 0 : 62
        visible: !root.chromeHidden
        color: root.colPaper
        z: 10

        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 2
            color: root.colBorder
        }

        Text {
            anchors.left: parent.left
            anchors.leftMargin: 28
            anchors.verticalCenter: parent.verticalCenter
            text: root.syncedAtIST
                ? ("Synced " + root.syncedAtIST + " · Pinch to zoom · Double-tap · Tap for full screen")
                : "Pinch to zoom · Double-tap · Tap for full screen"
            font.pixelSize: 19
            color: root.colInkMuted
        }

        Rectangle {
            anchors.right: parent.right
            anchors.rightMargin: 28
            anchors.verticalCenter: parent.verticalCenter
            width: swapLabel.implicitWidth + 32
            height: 44
            radius: 10
            color: root.colPillBg
            border.color: root.colBorder
            border.width: 1

            Text {
                id: swapLabel
                anchors.centerIn: parent
                text: root.activePaper === "nyt" ? "Washington Post →" : "← NYT"
                font.pixelSize: 21
                font.bold: true
                color: root.colSapphire
            }
            MouseArea {
                anchors.fill: parent
                onClicked: root.selectPaper(root.activePaper === "nyt" ? "wp" : "nyt")
            }
        }
    }
}

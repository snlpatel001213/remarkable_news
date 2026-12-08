import QtQuick 2.15

// =============================================================================
// NewsApp.qml — Minimal Daily Front-Page Reader for reMarkable Paper Pro
//
// Features:
//   - Two-finger pinch-to-zoom (1.0x..4.0x), 1-finger pan, double-tap zoom
//   - Single-tap to toggle distraction-free full-screen mode
//   - Manual Refresh button (calls local loopback http://127.0.0.1:17891/refresh)
//   - Clear E-Ink error banner & empty-state messages when a paper is unavailable
//     or Wi-Fi / download fails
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
    readonly property color colTerracotta: "#D9381E"
    readonly property color colErrBg: "#FDF2F0"
    readonly property color colErrText: "#8A1C12"

    readonly property string dataDir: "file:///home/root/.local/share/remarkable_news"
    readonly property string refreshEndpoint: "http://127.0.0.1:17891/refresh"

    property string activePaper: "nyt"      // "nyt" | "wp"
    property bool chromeHidden: false
    property double cacheBust: 0

    // Refresh & error state
    property bool refreshing: false
    property string refreshError: ""
    property bool errorDismissed: false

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
    property string syncedAt: ""
    property string nytEditionDate: ""
    property string wpEditionDate: ""
    property string nytError: ""
    property string wpError: ""
    property string lastError: ""
    property bool nytOk: false
    property bool wpOk: false

    signal closed()

    function openNews() {
        cacheBust = Date.now();
        chromeHidden = false;
        errorDismissed = false;
        refreshError = "";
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
        errorDismissed = false;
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
        return months[m] + " " + d + ", " + parts[0];
    }

    function activeEditionLabel() {
        var iso = (activePaper === "nyt" && nytEditionDate) ? nytEditionDate
                : (activePaper === "wp" && wpEditionDate) ? wpEditionDate
                : editionUSDate;
        return iso ? (formatDisplayDate(iso) + " · US") : "Daily Edition";
    }

    function activeErrorMessage() {
        if (refreshError && refreshError.length > 0) {
            return refreshError;
        }
        var paperErr = (activePaper === "nyt") ? nytError : wpError;
        if (paperErr && paperErr.length > 0) {
            var cachedIso = (activePaper === "nyt") ? nytEditionDate : wpEditionDate;
            if (pageImage.status === Image.Ready && cachedIso && cachedIso !== editionUSDate) {
                return paperErr + " Showing cached " + formatDisplayDate(cachedIso) + " edition.";
            }
            return paperErr;
        }
        if (pageImage.status === Image.Error && !refreshing) {
            if (lastError && lastError.length > 0) {
                return lastError;
            }
            return (activePaper === "nyt" ? "New York Times" : "Washington Post") +
                   " front page is not downloaded yet. Tap Refresh to download.";
        }
        return "";
    }

    function applyStateObj(obj) {
        if (!obj) return;
        editionUSDate = obj.edition_us_date || "";
        syncedAt = obj.synced_at || obj.synced_at_ist || "";
        nytEditionDate = obj.nyt_edition_date || "";
        wpEditionDate = obj.wp_edition_date || "";
        nytError = obj.nyt_error || "";
        wpError = obj.wp_error || "";
        lastError = obj.last_error || "";
        nytOk = !!obj.nyt_ok;
        wpOk = !!obj.wp_ok;
    }

    function loadState() {
        try {
            var xhr = new XMLHttpRequest();
            xhr.open("GET", dataDir + "/state.json?t=" + Date.now(), true);
            xhr.onreadystatechange = function() {
                if (xhr.readyState === XMLHttpRequest.DONE) {
                    if (xhr.responseText && xhr.responseText.length > 2) {
                        try {
                            applyStateObj(JSON.parse(xhr.responseText));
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

    function triggerManualRefresh() {
        if (refreshing) return;
        refreshing = true;
        refreshError = "";
        errorDismissed = false;

        try {
            var xhr = new XMLHttpRequest();
            xhr.open("POST", refreshEndpoint, true);
            xhr.onreadystatechange = function() {
                if (xhr.readyState !== XMLHttpRequest.DONE) return;
                refreshing = false;
                if (xhr.status === 0) {
                    refreshError = "Sync service is not running. Re-start via /home/root/.config/rmNews/start.sh.";
                    return;
                }
                if (xhr.responseText && xhr.responseText.length > 2) {
                    try {
                        var res = JSON.parse(xhr.responseText);
                        if (res.state) {
                            applyStateObj(res.state);
                        }
                        if (!res.ok) {
                            // Prefer per-paper error if present; otherwise show top-level error (e.g. Wi-Fi off)
                            var hasPerPaperErr = (res.state && (res.state.nyt_error || res.state.wp_error));
                            if (!hasPerPaperErr && res.error) {
                                refreshError = res.error;
                            }
                        } else {
                            refreshError = "";
                        }
                    } catch (pe) {
                        refreshError = "Unexpected response from sync service.";
                    }
                } else if (xhr.status >= 400) {
                    refreshError = "Refresh failed (HTTP " + xhr.status + ").";
                }
                cacheBust = Date.now();
                resetZoom();
            };
            xhr.send();
        } catch (e) {
            refreshing = false;
            refreshError = "Could not start refresh: " + e;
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
            anchors.leftMargin: 24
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
                    width: 116
                    height: 48
                    radius: 10
                    color: root.activePaper === "nyt" ? root.colInk : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "NYT"
                        font.pixelSize: 23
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
                    width: 236
                    height: 48
                    radius: 10
                    color: root.activePaper === "wp" ? root.colInk : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "Washington Post"
                        font.pixelSize: 23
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
            anchors.horizontalCenterOffset: -10
            text: root.activeEditionLabel()
            font.pixelSize: 22
            font.weight: Font.Medium
            color: root.colInkSub
            visible: root.width >= 1200
        }

        // Right: Refresh, Zoom (- / Width or % / +), and Close
        Row {
            anchors.right: parent.right
            anchors.rightMargin: 24
            anchors.verticalCenter: parent.verticalCenter
            spacing: 10

            // Manual Refresh button
            Rectangle {
                width: root.refreshing ? 132 : 124
                height: 56
                radius: 12
                color: root.refreshing ? root.colSapphire : root.colWhite
                border.color: root.refreshing ? root.colSapphire : root.colBorder
                border.width: 2

                Text {
                    anchors.centerIn: parent
                    text: root.refreshing ? "Syncing..." : "↻ Refresh"
                    font.pixelSize: 21
                    font.bold: true
                    color: root.refreshing ? root.colWhite : root.colSapphire
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: !root.refreshing
                    onClicked: root.triggerManualRefresh()
                }
            }

            // Zoom Out (-)
            Rectangle {
                width: 50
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

            // Zoom Reset / Width toggle
            Rectangle {
                width: 106
                height: 56
                radius: 12
                color: root.zoomScale > 1.02 ? root.colSapphire : root.colWhite
                border.color: root.zoomScale > 1.02 ? root.colSapphire : root.colBorder
                border.width: 2

                Text {
                    anchors.centerIn: parent
                    text: root.zoomScale > 1.02 ? (Math.round(root.zoomScale * 100) + "%") : "Width"
                    font.pixelSize: 21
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
                width: 50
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
                width: 56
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
    // Status / Error Banner (Shown when refreshing or when a paper has an error)
    // -------------------------------------------------------------------------
    Rectangle {
        id: infoBanner
        property string errText: root.activeErrorMessage()
        property bool showRefreshBanner: root.refreshing
        property bool showErrorBanner: !root.refreshing && !root.errorDismissed && errText.length > 0 && pageImage.status === Image.Ready
        property bool bannerActive: !root.chromeHidden && (showRefreshBanner || showErrorBanner)

        anchors.top: topBar.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: bannerActive ? (bannerText.implicitHeight + 28) : 0
        visible: bannerActive
        color: showRefreshBanner ? root.colPillBg : root.colErrBg
        z: 9

        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: 2
            color: infoBanner.showRefreshBanner ? root.colBorder : root.colTerracotta
        }

        Text {
            id: bannerText
            anchors.left: parent.left
            anchors.leftMargin: 28
            anchors.right: dismissErrBtn.visible ? dismissErrBtn.left : parent.right
            anchors.rightMargin: 20
            anchors.verticalCenter: parent.verticalCenter
            wrapMode: Text.WordWrap
            font.pixelSize: 21
            font.weight: Font.Medium
            color: infoBanner.showRefreshBanner ? root.colInk : root.colErrText
            text: infoBanner.showRefreshBanner
                ? "Downloading NYT & Washington Post front pages (takes ~25s)..."
                : ("⚠  " + infoBanner.errText)
        }

        Rectangle {
            id: dismissErrBtn
            visible: infoBanner.showErrorBanner
            anchors.right: parent.right
            anchors.rightMargin: 24
            anchors.verticalCenter: parent.verticalCenter
            width: 44
            height: 44
            radius: 10
            color: root.colWhite
            border.color: root.colTerracotta
            border.width: 1

            Text {
                anchors.centerIn: parent
                text: "✕"
                font.pixelSize: 20
                font.bold: true
                color: root.colErrText
            }
            MouseArea {
                anchors.fill: parent
                onClicked: root.errorDismissed = true
            }
        }
    }

    // -------------------------------------------------------------------------
    // Main Newspaper Viewport (Native Pinch-to-Zoom + 1-Finger Pan + Double-Tap)
    // -------------------------------------------------------------------------
    Item {
        id: viewport
        anchors.top: infoBanner.bottom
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

        // Empty / Error State (when no cached PNG exists yet for this paper)
        Rectangle {
            anchors.centerIn: parent
            width: Math.min(parent.width - 120, 960)
            height: emptyCol.implicitHeight + 80
            radius: 18
            color: root.colWhite
            border.color: root.activeErrorMessage().length > 0 ? root.colTerracotta : root.colBorder
            border.width: 2
            visible: pageImage.status !== Image.Ready

            Column {
                id: emptyCol
                anchors.centerIn: parent
                width: parent.width - 80
                spacing: 20

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: pageImage.status === Image.Loading
                        ? "Loading front page..."
                        : root.refreshing
                        ? "Downloading front pages..."
                        : (root.activePaper === "nyt" ? "New York Times" : "Washington Post") + " Unavailable"
                    font.pixelSize: 30
                    font.bold: true
                    color: root.activeErrorMessage().length > 0 && !root.refreshing ? root.colErrText : root.colInk
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: root.refreshing
                        ? "Fetching NYT & Washington Post PDFs and rendering for Paper Pro..."
                        : (root.activeErrorMessage().length > 0
                            ? root.activeErrorMessage()
                            : "Front pages sync once daily at 8:00 AM PT\n(or automatically the next time Wi-Fi turns on).")
                    font.pixelSize: 22
                    color: root.colInkSub
                }

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: !root.refreshing && pageImage.status !== Image.Loading
                    width: 240
                    height: 58
                    radius: 12
                    color: root.colSapphire

                    Text {
                        anchors.centerIn: parent
                        text: "↻  Refresh Now"
                        font.pixelSize: 23
                        font.bold: true
                        color: root.colWhite
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.triggerManualRefresh()
                    }
                }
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
            text: root.syncedAt
                ? ("Synced " + root.syncedAt + " · Auto 08:00 PT · Pinch to zoom")
                : "Auto sync 08:00 PT · Pinch to zoom · Double-tap"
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

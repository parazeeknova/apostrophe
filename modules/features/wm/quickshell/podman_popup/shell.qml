import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "connectivity" as Panel

Panel.Popup {
    id: root

    ipcTarget: "podman_popup"
    centerVertical: true
    cardWidth: 320
    readonly property string helper: Qt.resolvedUrl("get_podman_status").toString().replace(/^file:\/\//, "")
    readonly property string fontName: "FiraCode Nerd Font"

    property var containers: []
    property var images: []
    property var networks: []
    property bool loaded: false
    property int tab: 0
    property string query: ""
    property string expandedContainer: ""
    property string expandedImage: ""
    property string expandedNetwork: ""
    property string pendingDelete: ""
    property string actionLabel: ""
    property string actionError: ""
    property string readError: ""
    property bool readFailed: false

    readonly property bool reading: reader.running
    readonly property bool busy: reader.running || podmanAction.running
    readonly property var filteredContainers: buildContainers()
    readonly property var filteredImages: buildImages()
    readonly property var filteredNetworks: buildNetworks()
    readonly property string heroSummary: summarizeContainers()

    function containerName(container) {
        const names = Array.isArray(container.Names) ? container.Names : [];
        const raw = names.length > 0 ? names[0] : container.Name ?? "unnamed";
        return String(raw).replace(/^\//, "") || "unnamed";
    }

    function normalizeState(state, status) {
        const value = String(state ?? "").toLowerCase();
        if (value !== "")
            return value;

        const text = String(status ?? "").toLowerCase();
        if (text.indexOf("up ") === 0)
            return "running";
        if (text.indexOf("exited") === 0)
            return "exited";
        if (text.indexOf("created") === 0)
            return "created";
        if (text.indexOf("paused") === 0)
            return "paused";
        return "unknown";
    }

    function normalizePodman(data) {
        const containerList = [];
        const imageList = [];
        const networkList = [];

        const rawContainers = Array.isArray(data.containers) ? data.containers : [];
        for (let index = 0; index < rawContainers.length; index++) {
            const raw = rawContainers[index];
            const state = normalizeState(raw.State, raw.Status);
            const ports = Array.isArray(raw.Ports) ? raw.Ports : [];
            containerList.push({
                id: raw.Id ?? raw.ID ?? "",
                name: containerName(raw),
                image: raw.Image ?? raw.ImageName ?? "",
                state: state,
                status: raw.Status ?? "",
                created: formatCreated(raw.CreatedAt ?? raw.Created),
                ports: ports,
                networks: Array.isArray(raw.Networks) ? raw.Networks : []
            });
        }

        const rawImages = Array.isArray(data.images) ? data.images : [];
        for (let index = 0; index < rawImages.length; index++) {
            const raw = rawImages[index];
            const tags = (raw.RepoTags ?? raw.Names ?? []).filter(tag => tag && tag.indexOf("<none>") === -1);
            const display = tags.length > 0 ? cleanImageName(tags[0]) : "untagged image";
            imageList.push({
                id: raw.Id ?? raw.ID ?? "",
                shortId: String(raw.Id ?? raw.ID ?? "").replace(/^sha256:/, "").substring(0, 12),
                name: display,
                tags: tags,
                size: Number(raw.Size) || 0,
                created: formatCreated(raw.Created ?? raw.CreatedAt),
                used: Number(raw.Containers) || 0,
                digest: raw.Digest ?? ""
            });
        }

        const rawNetworks = Array.isArray(data.networks) ? data.networks : [];
        for (let index = 0; index < rawNetworks.length; index++) {
            const raw = rawNetworks[index];
            const subnets = Array.isArray(raw.subnets) ? raw.subnets : [];
            networkList.push({
                id: raw.id ?? raw.Id ?? raw.name ?? String(index),
                name: raw.name ?? raw.Name ?? "unnamed network",
                driver: raw.driver ?? raw.Driver ?? "",
                interface: raw.network_interface ?? raw.NetworkInterface ?? "",
                subnets: subnets,
                created: formatCreated(raw.created ?? raw.Created),
                dns: raw.dns_enabled === true,
                ipv6: raw.ipv6_enabled === true
            });
        }

        containerList.sort((a, b) => {
            const rank = stateRank(a.state) - stateRank(b.state);
            return rank !== 0 ? rank : a.name.localeCompare(b.name);
        });

        images = imageList;
        networks = networkList;
        containers = containerList;
        loaded = true;
        readError = "";
        readFailed = false;
        if (expandedContainer !== "" && !containerList.some(container => container.id === expandedContainer))
            expandedContainer = "";
        if (expandedImage !== "" && !imageList.some(image => image.id === expandedImage))
            expandedImage = "";
        if (expandedNetwork !== "" && !networkList.some(network => network.id === expandedNetwork))
            expandedNetwork = "";
    }

    function cleanImageName(name) {
        return String(name).replace(/^docker\.io\/library\//, "").replace(/^docker\.io\//, "");
    }

    function formatCreated(value) {
        if (value === undefined || value === null || value === "")
            return "";
        if (typeof value === "number")
            return Qt.formatDateTime(new Date(value * 1000), "dd MMM yyyy");
        const date = new Date(value);
        if (!Number.isNaN(date.getTime()))
            return Qt.formatDateTime(date, "dd MMM yyyy");
        return String(value);
    }

    function formatBytes(bytes) {
        if (!bytes || bytes <= 0)
            return "0 B";
        if (bytes >= 1000000000)
            return (bytes / 1000000000).toFixed(1) + " GB";
        if (bytes >= 1000000)
            return Math.round(bytes / 1000000) + " MB";
        if (bytes >= 1000)
            return Math.round(bytes / 1000) + " KB";
        return bytes + " B";
    }

    function stateRank(state) {
        switch (state) {
        case "running":
            return 0;
        case "paused":
            return 1;
        case "restarting":
        case "starting":
        case "stopping":
            return 2;
        case "created":
            return 3;
        case "exited":
        case "stopped":
            return 4;
        default:
            return 5;
        }
    }

    function stateLabel(state) {
        switch (state) {
        case "running":
            return "Running";
        case "paused":
            return "Paused";
        case "restarting":
            return "Restarting";
        case "starting":
            return "Starting";
        case "stopping":
            return "Stopping";
        case "created":
            return "Created";
        case "exited":
        case "stopped":
            return "Exited";
        default:
            return "Unknown";
        }
    }

    function stateGlyph(state) {
        switch (state) {
        case "running":
            return "";
        case "paused":
            return "󰏥";
        case "restarting":
        case "starting":
        case "stopping":
            return "";
        case "created":
            return "";
        case "exited":
        case "stopped":
            return "";
        default:
            return "";
        }
    }

    function stateColor(state) {
        switch (state) {
        case "running":
            return Panel.Colors.tertiary;
        case "paused":
            return Panel.Colors.accent;
        case "restarting":
        case "starting":
        case "stopping":
            return Panel.Colors.secondary;
        case "created":
            return Panel.Colors.secondary;
        case "exited":
        case "stopped":
            return Panel.Colors.muted;
        default:
            return Panel.Colors.error;
        }
    }

    function portLabel(port) {
        const host = port.host_port ?? port.hostPort ?? port.HostPort;
        const container = port.container_port ?? port.containerPort ?? port.ContainerPort;
        const protocol = port.protocol ?? port.Protocol ?? "tcp";
        const target = container !== undefined && container !== null ? String(container) : "";
        if (host !== undefined && host !== null && String(host) !== target)
            return String(host) + " → " + target + "/" + protocol;
        return target + "/" + protocol;
    }

    function portsText(container) {
        if (!container.ports || container.ports.length === 0)
            return "";
        return container.ports.map(portLabel).join(", ");
    }

    function portSummary(container) {
        const count = container.ports?.length ?? 0;
        if (count === 0)
            return "";
        return count + (count === 1 ? " port" : " ports");
    }

    function detailFor(container) {
        const ports = portSummary(container);
        return ports === "" ? stateLabel(container.state) : stateLabel(container.state) + " · " + ports;
    }

    function matchesQuery(parts) {
        const needle = query.trim().toLowerCase();
        if (needle === "")
            return true;
        return parts.filter(part => part !== undefined && part !== null).join(" ").toLowerCase().indexOf(needle) !== -1;
    }

    function buildContainers() {
        return containers.filter(container => matchesQuery([container.name, container.image, container.state, container.status, container.networks.join(" "), portsText(container)]));
    }

    function buildImages() {
        return images.filter(image => matchesQuery([image.name, image.tags.join(" "), image.shortId, image.digest]));
    }

    function buildNetworks() {
        return networks.filter(network => matchesQuery([network.name, network.driver, network.interface, network.subnets.map(subnet => subnet.subnet ?? "").join(" ")]));
    }

    function summarizeContainers() {
        if (!loaded)
            return readFailed ? "Podman unavailable" : "Reading Podman…";
        if (containers.length === 0)
            return "No containers";
        let running = 0;
        let paused = 0;
        let stopped = 0;
        for (let index = 0; index < containers.length; index++) {
            const state = containers[index].state;
            if (state === "running")
                running++;
            else if (state === "paused")
                paused++;
            else
                stopped++;
        }
        const parts = [];
        if (running > 0)
            parts.push(running + " running");
        if (paused > 0)
            parts.push(paused + " paused");
        if (stopped > 0)
            parts.push(stopped + " stopped");
        return parts.join(" · ");
    }

    function tabSummary() {
        if (!loaded)
            return readFailed ? "Podman unavailable" : "Reading Podman…";
        if (tab === 0)
            return heroSummary;
        if (tab === 1) {
            if (images.length === 0)
                return "No images";
            let total = 0;
            for (let index = 0; index < images.length; index++)
                total += images[index].size;
            return total > 0 ? formatBytes(total) + " on disk" : "No image data";
        }
        if (networks.length === 0)
            return "No networks";
        const interfaces = networks.map(network => network.interface).filter(value => value !== "");
        if (interfaces.length > 0)
            return interfaces.join(", ");
        const drivers = [];
        for (let index = 0; index < networks.length; index++) {
            const driver = networks[index].driver;
            if (driver !== "" && drivers.indexOf(driver) === -1)
                drivers.push(driver);
        }
        return drivers.length > 0 ? drivers.join(", ") : "No network details";
    }

    function tabLabel(index) {
        return index === 0 ? "Containers" : index === 1 ? "Images" : "Networks";
    }

    function tabGlyph(index) {
        return index === 0 ? "" : index === 1 ? "" : "󰌗";
    }

    function tabCount(index) {
        return index === 0 ? containers.length : index === 1 ? images.length : networks.length;
    }

    function filterPlaceholder() {
        return tab === 0 ? "filter containers…" : tab === 1 ? "filter images…" : "filter networks…";
    }

    function selectTab(index) {
        if (tab === index)
            return;
        tab = index;
        query = "";
        pendingDelete = "";
    }

    function refresh() {
        if (reader.running || podmanAction.running)
            return;
        reader.running = true;
    }

    function toggleContainer(container) {
        pendingDelete = "";
        expandedContainer = expandedContainer === container.id ? "" : container.id;
    }

    function toggleImage(image) {
        expandedImage = expandedImage === image.id ? "" : image.id;
    }

    function toggleNetwork(network) {
        expandedNetwork = expandedNetwork === network.id ? "" : network.id;
    }

    function actionVerbLabel(verb) {
        return ({
                start: "Starting",
                stop: "Stopping",
                pause: "Pausing",
                unpause: "Resuming",
                restart: "Restarting",
                rm: "Removing"
            })[verb] ?? "Updating";
    }

    function runAction(verb, container, force) {
        if (podmanAction.running || container.id === "")
            return;
        pendingDelete = "";
        actionError = "";
        errorTimer.stop();
        actionLabel = actionVerbLabel(verb) + " " + container.name + "…";
        const command = ["podman", verb];
        if (force)
            command.push("-f");
        command.push(container.id);
        podmanAction.command = command;
        podmanAction.running = true;
    }

    function requestDelete(container) {
        if (pendingDelete === container.id) {
            pendingDelete = "";
            runAction("rm", container, true);
            return;
        }
        pendingDelete = container.id;
        deleteReset.restart();
    }

    function primaryAction(container) {
        return container.state === "running" || container.state === "stopping" ? "Stop" : container.state === "paused" ? "Resume" : "Start";
    }

    function primaryVerb(container) {
        return container.state === "paused" ? "unpause" : container.state === "running" || container.state === "stopping" ? "stop" : "start";
    }

    function primaryGlyph(container) {
        return container.state === "running" || container.state === "stopping" ? "" : "";
    }

    function openLogs(container) {
        pendingDelete = "";
        Quickshell.execDetached(["uwsm", "app", "--", "kitty", "-T", "podman logs: " + container.name, "podman", "logs", "-f", "--tail", "200", container.id]);
        root.closeRequested();
    }

    function subnetList(network) {
        return network.subnets.map(subnet => subnet.subnet ?? "").filter(value => value !== "").join(", ");
    }

    function gatewayList(network) {
        return network.subnets.map(subnet => subnet.gateway ?? "").filter(value => value !== "").join(", ");
    }

    Timer {
        interval: 5000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    Timer {
        id: refreshAfterAction
        interval: 220
        onTriggered: root.refresh()
    }

    Timer {
        id: errorTimer
        interval: 8000
        onTriggered: root.actionError = ""
    }

    Timer {
        id: deleteReset
        interval: 3200
        onTriggered: root.pendingDelete = ""
    }

    Process {
        id: reader

        command: [root.helper]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.normalizePodman(JSON.parse(text));
                } catch (_) {
                    root.readError = root.loaded ? "Could not read Podman. Showing the last known state." : "Could not read Podman.";
                    root.readFailed = !root.loaded;
                }
            }
        }

        onExited: (code, status) => {
            if (code !== 0 || status !== 0) {
                root.readError = root.loaded ? "Podman did not respond. Showing the last known state." : "Podman is unavailable.";
                root.readFailed = !root.loaded;
            }
        }
    }

    Process {
        id: podmanAction

        command: ["true"]
        running: false

        stderr: StdioCollector {
            id: actionStderr
        }

        onExited: (code, status) => {
            root.actionLabel = "";
            if (code !== 0 || status !== 0) {
                root.actionError = actionStderr.text.trim().replace(/^Error:\s*/i, "") || "Podman could not complete that action.";
                errorTimer.restart();
            }
            refreshAfterAction.restart();
        }
    }

    component Metric: RowLayout {
        id: metric

        required property string label
        required property string value
        Layout.fillWidth: true
        spacing: 7
        visible: value !== ""

        Panel.Caption {
            text: metric.label
            color: Panel.Colors.muted
        }

        Panel.Caption {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: metric.value
            horizontalAlignment: Text.AlignRight
            elide: Text.ElideMiddle
            wrapMode: Text.NoWrap
        }
    }

    component EmptyState: ColumnLayout {
        id: empty

        required property string glyph
        required property string title
        property string hint: ""

        Layout.fillWidth: true
        Layout.topMargin: 12
        Layout.bottomMargin: 10
        spacing: 3

        Panel.Caption {
            Layout.alignment: Qt.AlignHCenter
            text: empty.glyph
            font.pixelSize: 18
            color: Panel.Colors.muted
        }

        Panel.Caption {
            Layout.fillWidth: true
            text: empty.title
            horizontalAlignment: Text.AlignHCenter
            font.pixelSize: 9
            font.bold: true
        }

        Panel.Caption {
            Layout.fillWidth: true
            visible: text !== ""
            text: empty.hint
            horizontalAlignment: Text.AlignHCenter
            color: Panel.Colors.muted
            wrapMode: Text.Wrap
        }
    }

    component FilterField: Rectangle {
        id: filter

        property alias text: input.text
        property string placeholderText
        signal edited(string value)

        Layout.fillWidth: true
        implicitHeight: 18
        color: Panel.Colors.line
        border.width: 1
        border.color: input.activeFocus ? Panel.Colors.accent : Panel.Colors.line

        function clear() {
            input.clear();
        }

        Panel.Caption {
            anchors.left: parent.left
            anchors.leftMargin: 5
            anchors.verticalCenter: parent.verticalCenter
            text: ""
            color: Panel.Colors.muted
        }

        TextField {
            id: input

            anchors.left: parent.left
            anchors.leftMargin: 17
            anchors.right: clearFilter.left
            anchors.rightMargin: 1
            anchors.verticalCenter: parent.verticalCenter
            placeholderText: filter.placeholderText
            placeholderTextColor: Panel.Colors.muted
            color: Panel.Colors.accent
            selectionColor: Panel.Colors.highlight
            selectedTextColor: Panel.Colors.accent
            font.family: root.fontName
            font.pixelSize: 8
            background: null
            padding: 0
            leftPadding: 0
            rightPadding: 0
            Accessible.name: filter.placeholderText

            onTextChanged: filter.edited(text)
            Keys.onEscapePressed: event => {
                if (input.text !== "") {
                    input.clear();
                    event.accepted = true;
                }
            }

            Connections {
                target: root

                function onQueryChanged() {
                    if (input.text !== root.query)
                        input.text = root.query;
                }
            }
        }

        Panel.Control {
            id: clearFilter

            anchors.right: parent.right
            anchors.rightMargin: 1
            anchors.verticalCenter: parent.verticalCenter
            width: 16
            row: true
            visible: filter.text !== ""
            text: ""
            Accessible.name: "Clear filter"
            onClicked: input.clear()
        }
    }

    component ContainerRow: ColumnLayout {
        id: row

        required property var container
        readonly property bool expanded: root.expandedContainer === row.container.id

        Layout.fillWidth: true
        spacing: 2

        RowLayout {
            Layout.fillWidth: true
            spacing: 4

            Panel.Caption {
                Layout.preferredWidth: 10
                horizontalAlignment: Text.AlignHCenter
                text: root.stateGlyph(row.container.state)
                color: root.stateColor(row.container.state)
                font.pixelSize: 9
            }

            Panel.Control {
                Layout.fillWidth: true
                row: true
                selected: row.expanded
                text: row.container.name
                detail: root.detailFor(row.container)
                trailingMark: row.expanded ? "▾" : "▸"
                Accessible.name: row.container.name + ", " + root.stateLabel(row.container.state) + ", " + (row.expanded ? "expanded" : "collapsed")
                onClicked: root.toggleContainer(row.container)
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 14
            visible: row.expanded
            spacing: 2

            Metric {
                label: "Image"
                value: row.container.image
            }

            Metric {
                label: "Status"
                value: row.container.status
            }

            Metric {
                label: "Ports"
                value: root.portsText(row.container)
            }

            Metric {
                label: "Networks"
                value: row.container.networks.join(", ")
            }

            Metric {
                label: "Created"
                value: row.container.created
            }

            Metric {
                label: "ID"
                value: row.container.id.replace(/^sha256:/, "").substring(0, 12)
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 3
                spacing: 3

                Panel.Control {
                    Layout.fillWidth: true
                    text: root.primaryGlyph(row.container) + " " + root.primaryAction(row.container)
                    Accessible.name: root.primaryAction(row.container) + " " + row.container.name
                    enabled: !podmanAction.running
                    onClicked: root.runAction(root.primaryVerb(row.container), row.container)
                }

                Panel.Control {
                    Layout.fillWidth: true
                    visible: row.container.state === "running" || row.container.state === "paused"
                    text: " Restart"
                    Accessible.name: "Restart " + row.container.name
                    enabled: !podmanAction.running
                    onClicked: root.runAction("restart", row.container)
                }

                Panel.Control {
                    Layout.fillWidth: true
                    text: " Logs"
                    Accessible.name: "Open logs for " + row.container.name
                    enabled: !podmanAction.running
                    onClicked: root.openLogs(row.container)
                }

                Panel.Control {
                    Layout.fillWidth: true
                    text: root.pendingDelete === row.container.id ? "Confirm" : " Delete"
                    tone: root.pendingDelete === row.container.id ? Panel.Colors.error : Panel.Colors.accent
                    Accessible.name: root.pendingDelete === row.container.id ? "Confirm delete " + row.container.name : "Delete " + row.container.name
                    enabled: !podmanAction.running
                    onClicked: root.requestDelete(row.container)
                }
            }
        }
    }

    component ImageRow: ColumnLayout {
        id: row

        required property var image
        readonly property bool expanded: root.expandedImage === row.image.id

        Layout.fillWidth: true
        spacing: 2

        RowLayout {
            Layout.fillWidth: true
            spacing: 4

            Panel.Caption {
                Layout.preferredWidth: 10
                horizontalAlignment: Text.AlignHCenter
                text: ""
                color: Panel.Colors.muted
                font.pixelSize: 9
            }

            Panel.Control {
                Layout.fillWidth: true
                row: true
                selected: row.expanded
                text: row.image.name
                detail: root.formatBytes(row.image.size)
                trailingMark: row.expanded ? "▾" : "▸"
                Accessible.name: row.image.name + ", " + root.formatBytes(row.image.size) + ", " + (row.expanded ? "expanded" : "collapsed")
                onClicked: root.toggleImage(row.image)
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 14
            visible: row.expanded
            spacing: 2

            Metric {
                label: "Size"
                value: root.formatBytes(row.image.size)
            }

            Metric {
                label: "Created"
                value: row.image.created
            }

            Metric {
                label: "Tags"
                value: row.image.tags.length > 1 ? row.image.tags.slice(1).join(", ") : ""
            }

            Metric {
                label: "Used by"
                value: row.image.used > 0 ? row.image.used + (row.image.used === 1 ? " container" : " containers") : ""
            }

            Metric {
                label: "ID"
                value: row.image.shortId
            }

            Metric {
                label: "Digest"
                value: row.image.digest.replace(/^sha256:/, "")
            }
        }
    }

    component NetworkRow: ColumnLayout {
        id: row

        required property var network
        readonly property bool expanded: root.expandedNetwork === row.network.id

        Layout.fillWidth: true
        spacing: 2

        RowLayout {
            Layout.fillWidth: true
            spacing: 4

            Panel.Caption {
                Layout.preferredWidth: 10
                horizontalAlignment: Text.AlignHCenter
                text: "󰌗"
                color: Panel.Colors.muted
                font.pixelSize: 9
            }

            Panel.Control {
                Layout.fillWidth: true
                row: true
                selected: row.expanded
                text: row.network.name
                detail: row.network.driver
                trailingMark: row.expanded ? "▾" : "▸"
                Accessible.name: row.network.name + " network, " + row.network.driver + ", " + (row.expanded ? "expanded" : "collapsed")
                onClicked: root.toggleNetwork(row.network)
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 14
            visible: row.expanded
            spacing: 2

            Metric {
                label: "Driver"
                value: row.network.driver
            }

            Metric {
                label: "Subnet"
                value: root.subnetList(row.network)
            }

            Metric {
                label: "Gateway"
                value: root.gatewayList(row.network)
            }

            Metric {
                label: "Interface"
                value: row.network.interface
            }

            Metric {
                label: "DNS"
                value: row.network.dns ? "Enabled" : ""
            }

            Metric {
                label: "IPv6"
                value: row.network.ipv6 ? "Enabled" : ""
            }

            Metric {
                label: "Created"
                value: row.network.created
            }
        }
    }

    panelContent: Component {
        ColumnLayout {
            spacing: 5

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Panel.Caption {
                    text: root.tabGlyph(root.tab)
                    font.pixelSize: 12
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 1

                    Panel.Caption {
                        text: root.tabLabel(root.tab)
                        font.pixelSize: 9
                        font.bold: true
                    }

                    Panel.Caption {
                        Layout.fillWidth: true
                        text: root.actionLabel !== "" ? root.actionLabel : root.tabSummary()
                        color: Panel.Colors.muted
                        elide: Text.ElideRight
                    }
                }

                Panel.Control {
                    width: 22
                    text: ""
                    Accessible.name: "Refresh Podman containers"
                    enabled: !root.busy
                    onClicked: root.refresh()
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 3

                Repeater {
                    model: 3

                    Panel.Control {
                        Layout.fillWidth: true
                        row: true
                        selected: root.tab === index
                        tone: root.tab === index ? Panel.Colors.accent : Panel.Colors.muted
                        text: root.tabGlyph(index) + " " + root.tabLabel(index)
                        detail: String(root.tabCount(index))
                        Accessible.name: root.tabLabel(index) + ", " + root.tabCount(index) + (root.tabCount(index) === 1 ? " item" : " items")
                        onClicked: root.selectTab(index)
                    }
                }
            }

            FilterField {
                id: filterField

                placeholderText: root.filterPlaceholder()
                onEdited: value => root.query = value
            }

            Panel.Caption {
                Layout.fillWidth: true
                visible: root.actionError !== "" || (root.loaded && root.readError !== "")
                text: root.actionError !== "" ? root.actionError : root.readError
                color: Panel.Colors.error
                font.bold: true
                wrapMode: Text.Wrap
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 1
                color: Panel.Colors.line
            }

            ColumnLayout {
                Layout.fillWidth: true
                visible: !root.loaded
                spacing: 2

                EmptyState {
                    glyph: root.readFailed ? "\uea87" : "\ueb19"
                    title: root.readFailed ? "Podman unavailable" : "Reading Podman…"
                    hint: root.readFailed ? "Press refresh to try again." : ""
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                visible: root.loaded && root.tab === 0
                spacing: 2

                Repeater {
                    model: root.filteredContainers

                    ContainerRow {
                        required property var modelData
                        container: modelData
                    }
                }

                EmptyState {
                    visible: root.filteredContainers.length === 0
                    glyph: ""
                    title: root.query !== "" ? "No matches" : "No containers"
                    hint: root.query !== "" ? "Clear the filter to see everything." : "podman run -it alpine"
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                visible: root.loaded && root.tab === 1
                spacing: 2

                Repeater {
                    model: root.filteredImages

                    ImageRow {
                        required property var modelData
                        image: modelData
                    }
                }

                EmptyState {
                    visible: root.filteredImages.length === 0
                    glyph: ""
                    title: root.query !== "" ? "No matches" : "No images"
                    hint: root.query !== "" ? "Clear the filter to see everything." : "podman pull alpine"
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                visible: root.loaded && root.tab === 2
                spacing: 2

                Repeater {
                    model: root.filteredNetworks

                    NetworkRow {
                        required property var modelData
                        network: modelData
                    }
                }

                EmptyState {
                    visible: root.filteredNetworks.length === 0
                    glyph: "󰌗"
                    title: root.query !== "" ? "No matches" : "No networks"
                    hint: root.query !== "" ? "Clear the filter to see everything." : "No container networks reported."
                }
            }
        }
    }
}

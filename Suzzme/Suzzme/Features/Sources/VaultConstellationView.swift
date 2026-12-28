import SwiftUI

/// Represents a visual link edge between two notes in the vault constellation.
struct ConstellationEdge: Identifiable, Sendable, Equatable {
    enum EdgeKind: Sendable, Equatable {
        case wikilink
        case sharedTag(String)
    }

    var id: String { "\(from.uuidString)-\(to.uuidString)" }
    let from: UUID
    let to: UUID
    let kind: EdgeKind
}

/// Represents a visual node in the knowledge constellation.
struct ConstellationNode: Identifiable, Sendable, Equatable {
    let id: UUID
    let title: String
    let tags: [String]
    let wikilinks: [String]
    let degree: Int
    var position: CGPoint
}

/// Visual, interactive knowledge graph / constellation view for Obsidian vaults & local notes.
/// Connects notes via [[wikilinks]] and shared #tags with interactive node inspection.
struct VaultConstellationView: View {
    let notes: [LocalKnowledgeNote]
    let onSelectNote: (UUID) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedNodeID: UUID?
    @State private var panOffset: CGSize = .zero
    @State private var zoomScale: CGFloat = 1.0
    @GestureState private var gesturePan: CGSize = .zero
    @GestureState private var gestureZoom: CGFloat = 1.0

    private var nodes: [ConstellationNode] {
        buildNodes()
    }

    private var edges: [ConstellationEdge] {
        buildEdges()
    }

    private var selectedNode: ConstellationNode? {
        guard let id = selectedNodeID else { return nil }
        return nodes.first { $0.id == id }
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                // Background starfield / subtle canvas grid
                constellationBackground

                // Graph canvas
                Canvas { context, size in
                    let center = CGPoint(x: size.width / 2 + panOffset.width + gesturePan.width,
                                         y: size.height / 2 + panOffset.height + gesturePan.height)
                    let currentZoom = max(0.5, min(2.5, zoomScale * gestureZoom))

                    // Draw connecting edges
                    for edge in edges {
                        guard let fromNode = nodes.first(where: { $0.id == edge.from }),
                              let toNode = nodes.first(where: { $0.id == edge.to }) else { continue }

                        let p1 = transformPoint(fromNode.position, center: center, zoom: currentZoom)
                        let p2 = transformPoint(toNode.position, center: center, zoom: currentZoom)

                        let isConnectedToSelection = selectedNodeID == nil || edge.from == selectedNodeID || edge.to == selectedNodeID
                        let strokeColor = isConnectedToSelection
                            ? SuzzmeTheme.intelligencePrimary.opacity(edge.kind == .wikilink ? 0.8 : 0.4)
                            : Color.secondary.opacity(0.15)
                        let strokeWidth: CGFloat = isConnectedToSelection ? (edge.kind == .wikilink ? 2.5 : 1.5) : 1.0

                        var path = Path()
                        path.move(to: p1)
                        path.addLine(to: p2)
                        context.stroke(path, with: .color(strokeColor), lineWidth: strokeWidth)
                    }

                    // Draw node circles & text
                    for node in nodes {
                        let p = transformPoint(node.position, center: center, zoom: currentZoom)
                        let isSelected = node.id == selectedNodeID
                        let isConnected = selectedNodeID == nil || edges.contains {
                            ($0.from == selectedNodeID && $0.to == node.id) || ($0.to == selectedNodeID && $0.from == node.id) || node.id == selectedNodeID
                        }

                        let radius: CGFloat = (isSelected ? 22 : max(14, CGFloat(12 + min(node.degree * 2, 10)))) * currentZoom
                        let nodeRect = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)

                        // Glow if selected
                        if isSelected {
                            var glowPath = Path()
                            glowPath.addEllipse(in: nodeRect.insetBy(dx: -6, dy: -6))
                            context.fill(glowPath, with: .color(SuzzmeTheme.intelligencePrimary.opacity(0.3)))
                        }

                        // Node fill
                        var nodePath = Path()
                        nodePath.addEllipse(in: nodeRect)
                        let fillColor = isSelected
                            ? SuzzmeTheme.intelligencePrimary
                            : (isConnected ? Color.accentColor.opacity(0.85) : Color.secondary.opacity(0.35))
                        context.fill(nodePath, with: .color(fillColor))

                        // Node border
                        context.stroke(nodePath, with: .color(Color.white.opacity(0.6)), lineWidth: isSelected ? 2 : 1)

                        // Title text
                        let text = Text(node.title)
                            .font(.system(size: max(9, 11 * currentZoom), weight: isSelected ? .bold : .medium))
                            .foregroundColor(isConnected ? (colorScheme == .dark ? .white : .primary) : .secondary)

                        let resolved = context.resolve(text)
                        context.draw(resolved, at: CGPoint(x: p.x, y: p.y + radius + 10 * currentZoom), anchor: .top)
                    }
                }
                .gesture(
                    DragGesture()
                        .updating($gesturePan) { value, state, _ in
                            state = value.translation
                        }
                        .onEnded { value in
                            panOffset.width += value.translation.width
                            panOffset.height += value.translation.height
                        }
                )
                .simultaneousGesture(
                    MagnificationGesture()
                        .updating($gestureZoom) { value, state, _ in
                            state = value
                        }
                        .onEnded { value in
                            zoomScale = max(0.5, min(2.5, zoomScale * value))
                        }
                )
                .onTapGesture { location in
                    handleTap(at: location, in: geometry.size)
                }

                // Top Controls & Stats
                VStack {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Vault Constellation")
                                .font(.headline)
                            Text("\(notes.count) notes · \(edges.count) connections")
                                .font(.caption)
                                .foregroundStyle(SuzzmeTheme.textSecondary)
                        }
                        Spacer()
                        Button(action: resetView) {
                            Label("Center", systemImage: "scope")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Reset view to center")
                    }
                    .padding()
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal)
                    .padding(.top, 8)

                    Spacer()

                    // Selected Node Detail Card
                    if let selected = selectedNode {
                        selectedNodeCard(selected)
                            .padding(.horizontal)
                            .padding(.bottom, 12)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
        }
    }

    // MARK: - Selected Node Detail Overlay

    private func selectedNodeCard(_ node: ConstellationNode) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "doc.text.fill")
                    .foregroundStyle(SuzzmeTheme.intelligencePrimary)
                Text(node.title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Button {
                    withAnimation { selectedNodeID = nil }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.secondary)
                }
                .buttonStyle(.plain)
            }

            if !node.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(node.tags, id: \.self) { tag in
                            Text("#\(tag)")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(SuzzmeTheme.intelligencePrimary.opacity(0.12), in: Capsule())
                                .foregroundStyle(SuzzmeTheme.intelligencePrimary)
                        }
                    }
                }
            }

            HStack {
                Text("\(node.degree) connected \(node.degree == 1 ? "link" : "links")")
                    .font(.caption)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
                Spacer()
                Button {
                    onSelectNote(node.id)
                } label: {
                    Label("Open Note", systemImage: "arrow.right.circle.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(SuzzmeTheme.intelligencePrimary.opacity(0.3), lineWidth: 1))
    }

    private var constellationBackground: some View {
        Rectangle()
            .fill(colorScheme == .dark ? Color.black.opacity(0.4) : Color.secondary.opacity(0.04))
    }

    // MARK: - Geometry & Graph Calculations

    private func transformPoint(_ point: CGPoint, center: CGPoint, zoom: CGFloat) -> CGPoint {
        CGPoint(x: center.x + point.x * zoom, y: center.y + point.y * zoom)
    }

    private func handleTap(at location: CGPoint, in size: CGSize) {
        let center = CGPoint(x: size.width / 2 + panOffset.width, y: size.height / 2 + panOffset.height)
        let currentZoom = zoomScale

        for node in nodes {
            let p = transformPoint(node.position, center: center, zoom: currentZoom)
            let distance = hypot(location.x - p.x, location.y - p.y)
            let touchTarget: CGFloat = max(28, 20 * currentZoom)

            if distance <= touchTarget {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    selectedNodeID = (selectedNodeID == node.id) ? nil : node.id
                }
                return
            }
        }
        withAnimation { selectedNodeID = nil }
    }

    private func resetView() {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
            panOffset = .zero
            zoomScale = 1.0
            selectedNodeID = nil
        }
    }

    private func buildNodes() -> [ConstellationNode] {
        guard !notes.isEmpty else { return [] }
        let count = notes.count
        let radius = max(110.0, min(240.0, Double(count) * 22.0))

        return notes.enumerated().map { index, note in
            let angle = (Double(index) / Double(count)) * (2.0 * .pi)
            // Add slight organic offset so nodes don't sit on a rigid circle
            let jitterRadius = radius + (Double(index % 3) * 25.0 - 25.0)
            let x = CGFloat(cos(angle) * jitterRadius)
            let y = CGFloat(sin(angle) * jitterRadius)

            let wikilinks = note.effectiveWikilinks
            let tags = note.effectiveTags

            // Calculate node degree (in + out connections)
            let titleLower = note.title.lowercased()
            let inDegree = notes.filter { other in
                other.id != note.id && other.effectiveWikilinks.contains { $0.lowercased() == titleLower }
            }.count
            let outDegree = wikilinks.count
            let tagOverlap = notes.filter { other in
                other.id != note.id && !Set(other.effectiveTags).isDisjoint(with: Set(tags))
            }.count

            let degree = inDegree + outDegree + min(tagOverlap, 3)

            return ConstellationNode(
                id: note.id,
                title: note.title,
                tags: tags,
                wikilinks: wikilinks,
                degree: degree,
                position: CGPoint(x: x, y: y)
            )
        }
    }

    private func buildEdges() -> [ConstellationEdge] {
        var edges: [ConstellationEdge] = []
        var seen = Set<String>()

        for note in notes {
            let wikilinks = note.effectiveWikilinks
            for link in wikilinks {
                let linkLower = link.lowercased()
                if let target = notes.first(where: { $0.title.lowercased() == linkLower && $0.id != note.id }) {
                    let key = note.id < target.id ? "\(note.id)-\(target.id)" : "\(target.id)-\(note.id)"
                    if seen.insert(key).inserted {
                        edges.append(ConstellationEdge(from: note.id, to: target.id, kind: .wikilink))
                    }
                }
            }

            // Also connect shared tags (limit to 1 edge per pair)
            let tags = Set(note.effectiveTags)
            guard !tags.isEmpty else { continue }

            for other in notes where other.id != note.id {
                let otherTags = Set(other.effectiveTags)
                let common = tags.intersection(otherTags)
                if let firstCommon = common.first {
                    let key = note.id < other.id ? "\(note.id)-\(other.id)" : "\(other.id)-\(note.id)"
                    if seen.insert(key).inserted {
                        edges.append(ConstellationEdge(from: note.id, to: other.id, kind: .sharedTag(firstCommon)))
                    }
                }
            }
        }

        return edges
    }
}

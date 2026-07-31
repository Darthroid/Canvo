//
//  CanvasView.swift
//  Canvo
//
//  Created by Олег Комаристый on 06.07.2026.
//

import SwiftUI

struct CanvasView: View {
    @Environment(AppModel.self) private var appModel
    @EnvironmentObject private var themeStore: ThemeStore

    @Binding var scale: CGFloat
    @Binding var offset: CGSize
    @Binding var nodeSizes: [String: CGSize]
    
    @State var dragStartPositions: [String: SIMD3<Float>] = [:]
    @State var draggedNodeIds: Set<String> = []
    
    @State private var selectionStartScreen: CGPoint? = nil
    @State private var selectionCurrentScreen: CGPoint? = nil
    @State private var selectionActive: Bool = false
    @State private var selectionStartedOnEmptyArea: Bool = false
    
    @State private var viewSize: CGSize = .zero

    let searchResults: [Node]
    let showGrid: Bool

    let onDetail: (Node) -> Void
    let onLink: (Node) -> Void
    let onDelete: (Node) -> Void
    
    var body: some View {
        GeometryReader { geo in
            ZStack {
                
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(selectionGesture)
                
                ZStack {
                    let isFocused = appModel.session.focusMode != nil
                    
                    // Canvas grid
                    if showGrid {
                        GridLayer(offset: offset, scale: scale)
                    }
                    
                    let visibleNodes = appModel.visibleNodes
                    let nodeMap = Dictionary(
                        uniqueKeysWithValues: visibleNodes.map { ($0.id, $0) }
                    )

                    let visibleConnections = appModel.visibleConnections
                    
                    ZStack {
                        // Connections
                        ForEach(visibleConnections) { c in
                            if let a = nodeMap[c.fromNodeId],
                               let b = nodeMap[c.toNodeId]  {
                                let shouldFocus = appModel.session.focusNodeIds.contains(c.fromNodeId) && appModel.session.focusNodeIds.contains(c.toNodeId)
                                ConnectionView(
                                    fromCenter: a.position.position2D,
                                    fromSize: nodeSizes[a.id] ?? .zero,
                                    toCenter: b.position.position2D,
                                    toSize: nodeSizes[b.id] ?? .zero
                                )
                                .stroke(
                                    themeStore.theme.canvasTheme.connector,
                                    lineWidth: 2
                                )
                                .opacity(!isFocused ? 1 : (shouldFocus ? 1 : 0.1))
                            }

                        }
                        
                        // Nodes
                        ForEach(visibleNodes) { node in
                            let isSelected = appModel.session.selectedNodeIds.contains(node.id)
                            let isExpanded = appModel.session.expandedNodeIds.contains(node.id)
                            let nodeView = NodeView(
                                node: node,
                                isSelected: isSelected,
                                isExpanded: isExpanded,
                                isMatchingSearch: searchResults.contains(where: { $0.id == node.id }),
                                toolbarEnabled: true,
                                onSizeChange: { size in
                                    nodeSizes[node.id] = size
                                },
                                onDetail: { onDetail(node) },
                                onLink: { onLink(node) },
                                onDelete: { onDelete(node) }
                            )
                            .equatable()
                            .opacity(!isFocused ? 1 : (appModel.session.focusNodeIds.contains(node.id) ? 1 : 0.1))
                            .position(node.position.position2D)
                            .zIndex(isSelected || isExpanded ? 100 : 0)
                            .onTapGesture(count: 1) {
                                withAnimation {
                                    if appModel.session.selectedNodeIds.contains(node.id) {
                                        appModel.session.selectedNodeIds.remove(node.id)
                                    } else {
                                        appModel.session.selectedNodeIds.insert(node.id)
                                    }
                                }
                            }
                            .onTapGesture(count: 2) {
                                withAnimation(.bouncy(duration: 0.2)) {
                                    if appModel.session.expandedNodeIds.contains(node.id) {
                                        appModel.session.expandedNodeIds.remove(node.id)
                                    } else {
                                        appModel.session.expandedNodeIds.insert(node.id)
                                    }
                                }
                            }

                            if appModel.session.selectedNodeIds.contains(node.id) {
                                nodeView.gesture(nodeDrag(node))
                            } else {
                                nodeView
                            }
                        }
                        
                        // Debug marker for node creation (DO NOT REMOVE!)
                        Circle()
                            .fill(Color.clear)
                            .frame(width: 12, height: 12)
                            .position(
                                x: CGFloat(appModel.session.pendingNodePosition?.x ?? 0),
                                y: CGFloat(appModel.session.pendingNodePosition?.y ?? 0)
                            )
                            .opacity(appModel.session.pendingNodePosition == nil ? 0 : 0.7)
                    }
                    .scaleEffect(scale)
                    .offset(offset)
                    .coordinateSpace(name: "canvas")
                }
                
            }
            .overlay(alignment: .topLeading) {
                if let start = selectionStartScreen, let current = selectionCurrentScreen, selectionActive {
                    let rect = CGRect(
                        x: min(start.x, current.x),
                        y: min(start.y, current.y),
                        width: abs(current.x - start.x),
                        height: abs(current.y - start.y)
                    )
                    ZStack {
                        Rectangle()
                            .fill(themeStore.theme.canvasTheme.selection.opacity(0.12))
                        Rectangle()
                            .stroke(themeStore.theme.canvasTheme.selection, style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
                    }
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.minX + rect.width / 2, y: rect.minY + rect.height / 2)
                    .allowsHitTesting(false)
                }
            }
            .coordinateSpace(name: "canvasRoot")
            .background(
                themeStore.theme.canvasTheme.background
                    .ignoresSafeArea()
            )
            .onAppear {
                viewSize = geo.size
            }
            .onChange(of: geo.size) { _, new in
                viewSize = new
            }
        }
    }
}

extension CanvasView {
    func nodeDrag(_ node: Node) -> some Gesture {
        DragGesture(coordinateSpace: .named("canvas"))
            .onChanged { value in
                // ignore if node is not selected
                guard appModel.session.selectedNodeIds.contains(node.id) else {
                    return
                }

                let movingIds = appModel.session.selectedNodeIds

                // remember start positions
                for id in movingIds {
                    if dragStartPositions[id] == nil,
                       let n = appModel.node(forId: id) {
                        dragStartPositions[id] = n.position
                    }
                }

                // ovserve all dragged nodes
                draggedNodeIds.formUnion(movingIds)

                // calculate offset
                let dx = Float(value.translation.width) / Float(scale)
                let dy = Float(value.translation.height) / Float(scale)

                // apply offset to nodes (without saving)
                for id in movingIds {
                    guard let start = dragStartPositions[id],
                          let n = appModel.node(forId: id) else { continue }
                    n.x = start.x + dx
                    n.y = start.y + dy
                }
            }
            .onEnded { _ in
                // gather data for batch actions
                var nodeIds: [String] = []
                var oldPositions: [SIMD3<Float>] = []
                var newPositions: [SIMD3<Float>] = []

                for id in draggedNodeIds {
                    guard let start = dragStartPositions[id],
                          let node = appModel.node(forId: id) else { continue }
                    let end = node.position
                    if start != end {
                        nodeIds.append(id)
                        oldPositions.append(start)
                        newPositions.append(end)
                    }
                }

                // if there are changes, perform batch actions
                if !nodeIds.isEmpty {
                    appModel.moveNodes(
                        ids: nodeIds,
                        oldPositions: oldPositions,
                        newPositions: newPositions
                    )
                }

                // cleanup
                for id in draggedNodeIds {
                    dragStartPositions.removeValue(forKey: id)
                }
                draggedNodeIds.removeAll()
            }
    }
    
    private func nodeScreenRect(_ node: Node) -> CGRect {
        let centerCanvas = node.position.position2D
        let sizeCanvas = nodeSizes[node.id] ?? .zero
        let sizeScreen = sizeCanvas * scale
        let viewCenter = CGPoint(x: viewSize.width / 2, y: viewSize.height / 2)
        // Apply the same transform as SwiftUI: scale around view center, then translate by offset
        let transformedCenter = CGPoint(
            x: viewCenter.x + (centerCanvas.x - viewCenter.x) * scale + offset.width,
            y: viewCenter.y + (centerCanvas.y - viewCenter.y) * scale + offset.height
        )
        return CGRect(
            x: transformedCenter.x - sizeScreen.width / 2,
            y: transformedCenter.y - sizeScreen.height / 2,
            width: sizeScreen.width,
            height: sizeScreen.height
        )
    }
    
    private func isPointOnAnyNode(screenPoint: CGPoint) -> Bool {
        for node in appModel.visibleNodes {
            if nodeScreenRect(node).contains(screenPoint) {
                return true
            }
        }
        return false
    }
    
    private func applySelection(using screenRect: CGRect) {
        var selected: Set<String> = []
        for node in appModel.visibleNodes {
            if nodeScreenRect(node).intersects(screenRect) {
                selected.insert(node.id)
            }
        }
        withAnimation {
            appModel.session.selectedNodeIds = selected
        }
    }
    
    private var selectionGesture: some Gesture {
        let longPress = LongPressGesture(minimumDuration: 0.35)
        let drag = DragGesture(coordinateSpace: .named("canvasRoot"))
        return longPress.sequenced(before: drag)
            .onChanged { value in
                switch value {
                case .first(true):
                    // Waiting for drag to begin
                    break
                case .second(true, let drag?):
                    let start = drag.startLocation
                    let current = drag.location
                    if selectionStartScreen == nil {
                        // Determine if we started on empty area
                        selectionStartedOnEmptyArea = !isPointOnAnyNode(screenPoint: start)
                        selectionActive = selectionStartedOnEmptyArea
                        if selectionActive {
                            selectionStartScreen = start
                            NotificationCenter.default.post(name: .init("canvasSelectionLock"), object: nil)
                        }
                    }
                    if selectionActive {
                        selectionCurrentScreen = current
                    }
                default:
                    break
                }
            }
            .onEnded { value in
                NotificationCenter.default.post(name: .init("canvasSelectionUnlock"), object: nil)
                defer {
                    selectionStartScreen = nil
                    selectionCurrentScreen = nil
                    selectionActive = false
                    selectionStartedOnEmptyArea = false
                }
                guard case .second(true, let drag?) = value else { return }
                guard selectionStartedOnEmptyArea else { return }
                let start = drag.startLocation
                let end = drag.location
                let rect = CGRect(
                    x: min(start.x, end.x),
                    y: min(start.y, end.y),
                    width: abs(end.x - start.x),
                    height: abs(end.y - start.y)
                )
                // Ignore tiny drags
                if rect.width < 2 || rect.height < 2 { return }
                applySelection(using: rect)
            }
    }
}


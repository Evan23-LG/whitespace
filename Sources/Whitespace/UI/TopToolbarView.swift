import SwiftUI
import UniformTypeIdentifiers

/// Excalidraw-style top toolbar: just the tools row, centered at the top of the
/// screen. Primary tool buttons plus the image, link, and "more tools" menus.
/// Everything binds to `CanvasController`.
struct TopToolbarView: View {
    @ObservedObject var controller: CanvasController

    var body: some View {
        tools
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .liquidGlassPanel(cornerRadius: 16)
    }

    private var tools: some View {
        HStack(spacing: 4) {
            Button { controller.toggleRailAction?() } label: {
                Image(systemName: "sidebar.left")
                    .frame(width: 30, height: 32)
                    .background(controller.railVisible ? Color(hex: 0x6965db) : .clear)
                    .foregroundStyle(controller.railVisible ? .white : .primary)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .help("Board browser (⌘B)")
            Divider().frame(height: 22).padding(.horizontal, 2)
            ForEach(Tool.primary, id: \.self) { tool in
                Button {
                    controller.tool = tool
                } label: {
                    Image(systemName: tool.symbol)
                        .frame(width: 30, height: 32)
                        .background(controller.tool == tool ? Color(hex: 0x6965db) : .clear)
                        .foregroundStyle(controller.tool == tool ? .white : .primary)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .help("\(tool.rawValue.capitalized) (\(String(tool.key)))")
            }
            Divider().frame(height: 22).padding(.horizontal, 2)
            Button { controller.insertImageAction?() } label: {
                Image(systemName: "photo").frame(width: 30, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .help("Insert image")
            Menu {
                Button("Link File or Folder…") { controller.linkFileAction?() }
                Button("Link URL…") { controller.linkURLAction?() }
            } label: {
                Image(systemName: "paperclip").frame(width: 30, height: 32)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Link a file, folder, or URL")

            Menu {
                Button("Shell") { controller.insertCellAction?("shell") }
                Button("Python") { controller.insertCellAction?("python") }
                Button("JavaScript") { controller.insertCellAction?("javascript") }
                Button("Ruby") { controller.insertCellAction?("ruby") }
                Button("Test Cell") { controller.insertTestCellAction?() }
                Divider()
                Button("Run Graph (⌘⇧↵)") { controller.runGraphAction?() }
                Button("Restart Kernels") { controller.restartKernelsAction?() }
            } label: {
                Image(systemName: "terminal").frame(width: 30, height: 32)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Insert a code cell")

            Menu {
                Button { controller.tool = .frame } label: { Label(Tool.frame.label, systemImage: Tool.frame.symbol) }
                Button { controller.tool = .laser } label: { Label(Tool.laser.label, systemImage: Tool.laser.symbol) }
                Button { controller.tool = .lasso } label: { Label(Tool.lasso.label, systemImage: Tool.lasso.symbol) }
            } label: {
                Image(systemName: "ellipsis.circle").frame(width: 30, height: 32)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More tools")

            Divider().frame(height: 22).padding(.horizontal, 2)
            Button { controller.toggleSidebarAction?() } label: {
                Image(systemName: "sidebar.right")
                    .frame(width: 30, height: 32)
                    .background(controller.sidebarVisible ? Color(hex: 0x6965db) : .clear)
                    .foregroundStyle(controller.sidebarVisible ? .white : .primary)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .help("Search, library, and vault sidebar")

            Divider().frame(height: 22).padding(.horizontal, 2)
            Button { controller.undoAction?() } label: {
                Image(systemName: "arrow.uturn.backward").frame(width: 30, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .help("Undo (⌘Z)")
            Button { controller.redoAction?() } label: {
                Image(systemName: "arrow.uturn.forward").frame(width: 30, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .help("Redo (⇧⌘Z)")
        }
    }
}

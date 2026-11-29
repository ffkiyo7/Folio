import AppKit

/// Replaces WebKit's context menu with Folio's three menus (Menus board): selected text, a link, blank area.
/// System items that already do the right thing (Copy, Look Up, Translate, Share) are reused.
enum WebContextMenu {
    private enum ID {
        static let copy = "WKMenuItemIdentifierCopy"
        static let lookUp = "WKMenuItemIdentifierLookUp"
        static let translate = "WKMenuItemIdentifierTranslate"
        static let share = "WKMenuItemIdentifierShareMenu"
        static let openLink = "WKMenuItemIdentifierOpenLink"
        static let copyLink = "WKMenuItemIdentifierCopyLink"
    }

    static func rebuild(_ menu: NSMenu, context: WebBridge.ContextInfo, model: ReaderModel) {
        var system: [String: NSMenuItem] = [:]
        for item in menu.items {
            if let id = item.identifier?.rawValue { system[id] = item }
        }
        #if DEBUG
        print("Folio context menu items:", menu.items.map { $0.identifier?.rawValue ?? $0.title })
        #endif
        menu.removeAllItems()

        let isLink = system[ID.openLink] != nil || system[ID.copyLink] != nil
        let isSelection = system[ID.copy] != nil

        if isLink, let href = context.href, let url = URL(string: href) {
            linkMenu(menu, url: url, raw: context.rawHref ?? href, model: model)
        } else if isSelection {
            selectionMenu(menu, text: context.text, system: system, model: model)
        } else {
            blankMenu(menu, context: context, model: model)
        }
    }

    private static func quoted(_ text: String) -> String {
        let flat = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return flat.count > 16 ? String(flat.prefix(16)) + "…" : flat
    }

    private static func selectionMenu(_ menu: NSMenu, text: String, system: [String: NSMenuItem], model: ReaderModel) {
        if let copy = system[ID.copy] {
            copy.title = "拷贝"
            menu.addItem(copy)
        }
        if model.kind.isMarkdown && !model.showSource {
            menu.addItem(ActionMenuItem("拷贝为 Markdown", shortcut: .copyMarkdown) { model.copySelectionAsMarkdown() })
        }
        if model.focused.annotatable {
            menu.addItem(.separator())
            menu.addItem(ActionMenuItem("高亮") { model.annotateSelection(withNote: false) })
            menu.addItem(ActionMenuItem("添加笔记…") { model.annotateSelection(withNote: true) })
        }
        if model.focused.comments.available {
            if !model.focused.annotatable { menu.addItem(.separator()) }
            menu.addItem(ActionMenuItem("评论…", shortcut: .comment) { model.focused.commentOnSelection() })
        }
        let q = quoted(text)
        var tail: [NSMenuItem] = []
        if let lookUp = system[ID.lookUp] {
            lookUp.title = q.isEmpty ? "查询" : "查询“\(q)”"
            lookUp.keyEquivalent = "d"
            lookUp.keyEquivalentModifierMask = [.control, .command]
            tail.append(lookUp)
        }
        if let translate = system[ID.translate] {
            translate.title = q.isEmpty ? "翻译" : "翻译“\(q)”"
            tail.append(translate)
        }
        if !tail.isEmpty {
            menu.addItem(.separator())
            tail.forEach(menu.addItem)
        }
        menu.addItem(.separator())
        if let share = system[ID.share] {
            share.title = "共享…"
            menu.addItem(share)
        } else {
            menu.addItem(shareItem([text]))
        }
    }

    private static func linkMenu(_ menu: NSMenu, url: URL, raw: String, model: ReaderModel) {
        menu.addItem(ActionMenuItem("打开") { model.followLink(url.absoluteString, newWindow: false) })
        if url.isFileURL && FileKind.isOpenable(url) && !url.hasDirectoryPath {
            let split = ActionMenuItem("在分屏中打开") { model.followLink(url.absoluteString, newWindow: false, newPane: true) }
            split.isEnabled = model.panes.count < ReaderModel.maxPanes || model.pane(showing: url) != nil
            menu.addItem(split)
        }
        menu.addItem(ActionMenuItem("在新窗口中打开") { model.followLink(url.absoluteString, newWindow: true) })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("拷贝链接") {
            Pasteboard.copy(url.isFileURL ? raw : url.absoluteString)
            model.showCopied("已拷贝链接")
        })
        if url.isFileURL {
            menu.addItem(ActionMenuItem("拷贝链接的完整路径") {
                Pasteboard.copy(url.standardizedFileURL.path)
                model.showCopied("已拷贝路径")
            })
        }
        menu.addItem(.separator())
        menu.addItem(shareItem([url]))
    }

    private static func blankMenu(_ menu: NSMenu, context: WebBridge.ContextInfo, model: ReaderModel) {
        if context.hasCommentTarget && model.focused.comments.available {
            menu.addItem(ActionMenuItem("评论…", shortcut: .comment) { model.focused.commentOnSelection() })
            menu.addItem(.separator())
        }
        let fm = FileManagerApp.current
        menu.addItem(ActionMenuItem("拷贝路径", shortcut: .copyPath) { model.copyPath() })
        menu.addItem(ActionMenuItem("拷贝文件名", shortcut: .copyFileName) { model.copyFileName() })
        menu.addItem(ActionMenuItem("拷贝全文为富文本", shortcut: .copyRichText) { model.copyAllAsRichText() })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("在编辑器中打开", shortcut: .openInEditor) { model.openInEditor() })
        menu.addItem(ActionMenuItem(fm.revealTitle, shortcut: .reveal) { model.reveal() })
        menu.addItem(.separator())
        if model.focused.canEdit {
            menu.addItem(ActionMenuItem("编辑", shortcut: .toggleSource) { model.toggleSource() })
        }
        let outline = ActionMenuItem("显示大纲", shortcut: .toggleSidebar) { model.toggleSidebar() }
        outline.state = model.sidebarVisible ? .on : .off
        menu.addItem(outline)
        menu.addItem(.separator())
        if let url = model.fileURL { menu.addItem(shareItem([url])) }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("设置…") { SettingsWindow.show() })
    }

    private static func shareItem(_ items: [Any]) -> NSMenuItem {
        let item = NSSharingServicePicker(items: items).standardShareMenuItem
        item.title = "共享…"
        return item
    }
}

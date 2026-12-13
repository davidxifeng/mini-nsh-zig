# Native Shell import audit

Reference checkout `e6c09eac4f889563f846dc2f838abe999b7074f0`. Run from the Zig repository root with a freshly built binary.

```sh
mise exec -- zig build
python3 scripts/upstream_imports.py --root ../native-shell --markdown docs/UPSTREAM_IMPORTS.md
```

## Public names

The base and plot rows use the component lists pinned in nsh-base. The desktop row combines the hand-written exports, Application and flat DesktopFiles functions. The Application row checks callable enumerable members on the headless JS object. The standard library row checks bare module resolution. These sets overlap the cases below.

| Surface | Present | Expected | Missing |
| --- | ---: | ---: | --- |
| nsh/base | 24 | 80 | `Accordion`, `AccordionHeader`, `AccordionItem`, `AccordionPanel`, `AccordionTrigger`, `Avatar`, `AvatarGroup`, `Calendar`, `Carousel`, `CarouselContent`, `CarouselItem`, `CarouselNext`, `CarouselPagination`, `CarouselPaginationItem`, `CarouselPrevious`, `Checkbox`, `Collapsible`, `ColorArea`, `ColorEyeDropper`, `ColorField`, `ColorPicker`, `ColorSlider`, `ColorSwatch`, `Combobox`, `DataTable`, `DatePicker`, `DiffView`, `DockArea`, `EmojiPicker`, `HoverCard`, `Link`, `MenuBar`, `MenuButton`, `NumberInput`, `OtpInput`, `Pagination`, `Scrollbar`, `SplitView`, `Table`, `TableBody`, `TableCaption`, `TableCell`, `TableFooter`, `TableHead`, `TableHeader`, `TableRow`, `Terminal`, `TimeField`, `TitleBar`, `Toast`, `ToastStack`, `Toggle`, `ToggleGroup`, `ToolbarGroup`, `ToolbarSeparator`, `Tree` |
| nsh/base/plot | 0 | 17 | `Arc`, `Area`, `Bar`, `Cell`, `Dot`, `Grid`, `Line`, `Pie`, `Plot`, `PlotAppearScope`, `PlotAxis`, `PlotLabel`, `RadialGrid`, `RadialLine`, `Rule`, `Sankey`, `Treemap` |
| nsh/desktop | 12 | 16 | `moveToTrash`, `openPath`, `pickSavePath`, `revealPath` |
| Application | 5 | 8 | `launchAtLogin`, `restart`, `setLaunchAtLogin` |
| standard modules | 7 | 11 | `console`, `net`, `url`, `zlib` |

## Upstream cases

Each distinct case selected by `tap id:case-…` in the listed scripts is linked independently with its original manifest using `--check-imports`. Only macos and desktop target macOS explicitly. Shared suites include platform-specific imports. A successful link leaves props, signatures, behavior, permissions, native presentation and performance unverified.

| Domain | Linked | Failed | Cases |
| --- | ---: | ---: | ---: |
| macos | 10 | 6 | 16 |
| desktop | 8 | 2 | 10 |
| base | 36 | 67 | 103 |
| core | 22 | 9 | 31 |
| events | 12 | 1 | 13 |
| layout | 7 | 2 | 9 |
| modules | 7 | 20 | 27 |
| paint | 20 | 0 | 20 |
| props | 21 | 3 | 24 |
| Total | 143 | 110 | 253 |

The checker reported 198 unique missing module/export pairs. Unresolved modules, assets or syntax errors can prevent further diagnostics. One missing export can affect many cases. A case can also need many exports.

## Failed cases

| Case | First failure category | Missing names or first diagnostic |
| --- | --- | --- |
| macos/base-dock | InvalidImports | `nsh/base.DockArea` |
| macos/base-split-view-widths | InvalidImports | `nsh/base.NavPage`, `nsh/base.NavStack`, `nsh/base.SplitView`, `nsh/base.createNavStack` |
| macos/mod-access-denied | UnsupportedModule | [imports] Cannot resolve 'nsh/mobile' from 'mod-access-denied.tsx' |
| macos/mod-standard-files | UnsupportedModule | [imports] Cannot resolve 'net' from 'mod-standard-files.tsx' |
| macos/mod-standard-system | UnsupportedModule | [imports] Cannot resolve 'console' from 'mod-standard-system.tsx' |
| macos/web-send-input | InvalidImports | `nsh.WebView` |
| desktop/link-hover | InvalidImports | `nsh/base.Link` |
| desktop/scrollbar-hover | InvalidImports | `nsh/base.Scrollbar` |
| base/base-accordion | InvalidImports | `nsh/base.Accordion`, `nsh/base.AccordionHeader`, `nsh/base.AccordionItem`, `nsh/base.AccordionPanel`, `nsh/base.AccordionTrigger` |
| base/base-avatar | InvalidImports | `nsh/base.Avatar`, `nsh/base.AvatarGroup` |
| base/base-calendar | InvalidImports | `nsh/base.Calendar` |
| base/base-calendar-default-month | InvalidImports | `nsh/base.Calendar`, `nsh/base.DatePicker` |
| base/base-calendar-parts | InvalidImports | `nsh/base.Calendar` |
| base/base-calendar-years | InvalidImports | `nsh/base.Calendar` |
| base/base-carousel | InvalidImports | `nsh/base.Carousel`, `nsh/base.CarouselContent`, `nsh/base.CarouselItem`, `nsh/base.CarouselNext`, `nsh/base.CarouselPagination`, `nsh/base.CarouselPaginationItem`, `nsh/base.CarouselPrevious` |
| base/base-checkbox | InvalidImports | `nsh/base.Checkbox` |
| base/base-collapsible | InvalidImports | `nsh/base.Collapsible` |
| base/base-collapsible-reveal | InvalidImports | `nsh/base.Collapsible` |
| base/base-color-picker | InvalidImports | `nsh/base.ColorArea`, `nsh/base.ColorEyeDropper`, `nsh/base.ColorField`, `nsh/base.ColorPicker`, `nsh/base.ColorSlider`, `nsh/base.ColorSwatch` |
| base/base-combobox | InvalidImports | `nsh/base.Combobox` |
| base/base-combobox-parts | InvalidImports | `nsh/base.Combobox` |
| base/base-data-table | InvalidImports | `nsh/base.DataTable` |
| base/base-data-table-activate | InvalidImports | `nsh/base.DataTable` |
| base/base-data-table-fit-grow | InvalidImports | `nsh/base.DataTable` |
| base/base-data-table-props | InvalidImports | `nsh/base.DataTable` |
| base/base-data-table-rows | InvalidImports | `nsh/base.DataTable` |
| base/base-date-picker | InvalidImports | `nsh/base.DatePicker` |
| base/base-date-picker-parts | InvalidImports | `nsh/base.DatePicker` |
| base/base-diff | InvalidImports | `nsh/base.DiffView` |
| base/base-diff-props | InvalidImports | `nsh/base.DiffView` |
| base/base-dock | InvalidImports | `nsh/base.DockArea` |
| base/base-dock-render-handle | InvalidImports | `nsh/base.DockArea` |
| base/base-dock-tab-scroll | InvalidImports | `nsh/base.DockArea` |
| base/base-dock-toolbar | InvalidImports | `nsh/base.DockArea` |
| base/base-emoji-picker | InvalidImports | `nsh/base.EmojiPicker` |
| base/base-emoji-picker-parts | InvalidImports | `nsh/base.EmojiPicker` |
| base/base-field-described-by | InvalidImports | `nsh/base.ColorField`, `nsh/base.ColorPicker`, `nsh/base.Combobox`, `nsh/base.DatePicker`, `nsh/base.NumberInput`, `nsh/base.OtpInput`, `nsh/base.TimeField` |
| base/base-host-accessibility | InvalidImports | `nsh/base.Collapsible` |
| base/base-hover-card | InvalidImports | `nsh/base.HoverCard` |
| base/base-link | InvalidImports | `nsh/base.Link` |
| base/base-menu-button | InvalidImports | `nsh/base.MenuButton` |
| base/base-nav-header-items | InvalidImports | `nsh/base.NavPage`, `nsh/base.NavStack`, `nsh/base.createNavStack` |
| base/base-nav-page | InvalidImports | `nsh/base.NavPage`, `nsh/base.NavStack`, `nsh/base.createNavStack` |
| base/base-nav-stack | InvalidImports | `nsh/base.NavPage`, `nsh/base.NavStack`, `nsh/base.createNavStack` |
| base/base-nav-stack-change | InvalidImports | `nsh/base.NavPage`, `nsh/base.NavStack`, `nsh/base.createNavStack` |
| base/base-nav-transition | InvalidImports | `nsh/base.NavPage`, `nsh/base.NavStack`, `nsh/base.createNavStack` |
| base/base-number-input | InvalidImports | `nsh/base.NumberInput` |
| base/base-otp-input | InvalidImports | `nsh/base.OtpInput` |
| base/base-pagination | InvalidImports | `nsh/base.Pagination` |
| base/base-plot | UnsupportedModule | [imports] Cannot resolve 'nsh/base/plot' from 'base-plot.tsx' |
| base/base-plot-paint | UnsupportedModule | [imports] Cannot resolve 'nsh/base/plot' from 'base-plot-paint.tsx' |
| base/base-rich-editor-accessory | UnsupportedModule | [imports] Cannot resolve 'nsh/mobile' from 'base-rich-editor-accessory.tsx' |
| base/base-rich-editor-details | InvalidImports | `nsh/base.Details`, `nsh/base.insertContentAt` |
| base/base-rich-editor-extensions | InvalidImports | `nsh/base.characterCount`, `nsh/base.exitSuggestion`, `nsh/base.insertMention`, `nsh/base.replaceSuggestion`, `nsh/base.setCharacterLimit`, `nsh/base.setLink`, `nsh/base.setSuggestionOpen`, `nsh/base.starterSchema`, `nsh/base.suggestion`, `nsh/base.toggleLink`, `nsh/base.unsetLink`, `nsh/base.withMention` |
| base/base-rich-editor-kit | InvalidImports | `nsh/base.Blockquote`, `nsh/base.Bold`, `nsh/base.BulletList`, `nsh/base.Code`, `nsh/base.CodeBlock`, `nsh/base.CodeBlockHighlight`, `nsh/base.Document`, `nsh/base.HardBreak`, `nsh/base.Heading`, `nsh/base.Highlight`, `nsh/base.History`, `nsh/base.HorizontalRule`, `nsh/base.Italic`, `nsh/base.ListItem`, `nsh/base.ListKeymap`, `nsh/base.OrderedList`, `nsh/base.Paragraph`, `nsh/base.RichExtension`, `nsh/base.RichLink`, `nsh/base.RichTextStyle`, `nsh/base.Strike`, `nsh/base.Subscript`, `nsh/base.Superscript`, `nsh/base.TaskItem`, `nsh/base.TaskList`, `nsh/base.TrailingNode`, `nsh/base.Typography`, `nsh/base.Underline`, `nsh/base.richExtension`, `nsh/base.starterSchema`, `nsh/base.suggestion`, `nsh/base.textRule` |
| base/base-rich-editor-search | InvalidImports | `nsh/base.findNext`, `nsh/base.findNextNoWrap`, `nsh/base.findPrev`, `nsh/base.findPrevNoWrap`, `nsh/base.replaceAll`, `nsh/base.replaceCurrent`, `nsh/base.replaceNext`, `nsh/base.replaceNextNoWrap`, `nsh/base.search`, `nsh/base.setSearchState`, `nsh/base.starterKit` |
| base/base-rich-editor-session | InvalidImports | `nsh/base.RichSchema`, `nsh/base.baseKeymap`, `nsh/base.defineSchema`, `nsh/base.first`, `nsh/base.inputRules`, `nsh/base.keymap`, `nsh/base.lift`, `nsh/base.liftListItem`, `nsh/base.markRule`, `nsh/base.markdownRules`, `nsh/base.selectAll`, `nsh/base.sinkListItem`, `nsh/base.splitListItem`, `nsh/base.starterKeymap`, `nsh/base.starterKit`, `nsh/base.starterSchema`, `nsh/base.textRule`, `nsh/base.textblockRule`, `nsh/base.typographyRules`, `nsh/base.wrapIn`, `nsh/base.wrapInList`, `nsh/base.wrappingRule` |
| base/base-rich-editor-tables | InvalidImports | `nsh/base.RichTable`, `nsh/base.RichTableCell`, `nsh/base.RichTableHeader`, `nsh/base.RichTableRow`, `nsh/base.addColumnAfter`, `nsh/base.addColumnBefore`, `nsh/base.addRowAfter`, `nsh/base.addRowBefore`, `nsh/base.deleteColumn`, `nsh/base.deleteRow`, `nsh/base.deleteTable`, `nsh/base.fixTables`, `nsh/base.goToNextCell`, `nsh/base.goToPreviousCell`, `nsh/base.insertTable`, `nsh/base.mergeCells`, `nsh/base.mergeOrSplit`, `nsh/base.moveTableColumn`, `nsh/base.moveTableRow`, `nsh/base.setCellAttribute`, `nsh/base.setCellSelection`, `nsh/base.setColumnWidth`, `nsh/base.setRowHeight`, `nsh/base.splitCell`, `nsh/base.toggleHeaderCell`, `nsh/base.toggleHeaderColumn`, `nsh/base.toggleHeaderRow` |
| base/base-safe-area-keyboard | InvalidImports | `nsh.Keyboard`, `nsh/base.NavPage`, `nsh/base.NavStack`, `nsh/base.createNavStack`, `nsh.keyboardFrame`, `nsh.reservedRegions`, `nsh.safeArea`, `nsh.safeAreaInsets` |
| base/base-scrollbar | InvalidImports | `nsh/base.Scrollbar` |
| base/base-set-theme | InvalidImports | `nsh/base.NavPage`, `nsh/base.NavStack`, `nsh/base.createNavStack` |
| base/base-split-view | InvalidImports | `nsh/base.NavPage`, `nsh/base.NavStack`, `nsh/base.SplitView`, `nsh/base.createNavStack` |
| base/base-status-bar | InvalidImports | `nsh/base.NavPage`, `nsh/base.NavStack`, `nsh/base.createNavStack` |
| base/base-table | InvalidImports | `nsh/base.Table`, `nsh/base.TableBody`, `nsh/base.TableCaption`, `nsh/base.TableCell`, `nsh/base.TableFooter`, `nsh/base.TableHead`, `nsh/base.TableHeader`, `nsh/base.TableRow` |
| base/base-terminal | InvalidImports | `nsh/base.Terminal` |
| base/base-terminal-props | InvalidImports | `nsh/base.Terminal` |
| base/base-time-field | InvalidImports | `nsh/base.TimeField` |
| base/base-time-field-parts | InvalidImports | `nsh/base.TimeField` |
| base/base-title-bar | InvalidImports | `nsh/base.TitleBar` |
| base/base-toast | InvalidImports | `nsh/base.Toast`, `nsh/base.ToastManager`, `nsh/base.ToastStack` |
| base/base-toggle | InvalidImports | `nsh/base.Toggle`, `nsh/base.ToggleGroup` |
| base/base-toolbar | InvalidImports | `nsh/base.Link`, `nsh/base.Toggle`, `nsh/base.ToggleGroup`, `nsh/base.ToolbarGroup`, `nsh/base.ToolbarSeparator` |
| base/base-transition-shader | InvalidImports | `nsh/base.NavPage`, `nsh/base.NavStack`, `nsh/base.createNavStack` |
| base/base-tree | InvalidImports | `nsh/base.Tree` |
| base/base-tree-slots | InvalidImports | `nsh/base.Tree` |
| core/core-canvas | InvalidImports | `nsh.CanvasGradient`, `nsh.CanvasRenderingContext2D`, `nsh.Path2D` |
| core/core-elements | InvalidImports | `nsh.PanResponder`, `nsh.Video`, `nsh.WebView` |
| core/core-offscreen-canvas | InvalidImports | `nsh.OffscreenCanvas` |
| core/core-primitives | InvalidImports | `nsh.CanvasGradient`, `nsh.CanvasRenderingContext2D`, `nsh.Path2D`, `nsh.Video`, `nsh.WebView` |
| core/core-resource | InvalidImports | `nsh.resource` |
| core/core-shader-effects | InvalidImports | `nsh.ScreenEffect`, `nsh.ScreenTransition`, `nsh.ShaderEffect`, `nsh.ShaderTransition` |
| core/web-available | InvalidImports | `nsh.WebView` |
| core/web-evaluate | InvalidImports | `nsh.WebView` |
| core/web-load | InvalidImports | `nsh.WebView` |
| events/events-media | InvalidImports | `nsh.Video`, `nsh.WebView` |
| layout/core-register-font | FileNotFound | [imports] Cannot resolve './fonts/Pacifico-Regular.ttf' from 'core-register-font.tsx' |
| layout/core-theme | FileNotFound | [imports] Cannot resolve './fonts/Pacifico-Regular.ttf' from 'core-theme.tsx' |
| modules/mod-accessibility | InvalidImports | `nsh.announce`, `nsh.setAccessibilityFocus` |
| modules/mod-android | UnsupportedModule | [imports] Cannot resolve 'nsh/mobile' from 'mod-android.tsx' |
| modules/mod-app-info | InvalidImports | `nsh.appInfo` |
| modules/mod-app-settings | UnsupportedModule | [imports] Cannot resolve 'nsh/mobile' from 'mod-app-settings.tsx' |
| modules/mod-desktop | InvalidImports | `nsh.setSnapToWindowMargin` |
| modules/mod-device | InvalidImports | `nsh.accentColor`, `nsh.fontScale`, `nsh.horizontalSizeClass`, `nsh.lifecycle`, `nsh.localeSettings`, `nsh.network`, `nsh.pixelRatio`, `nsh.setFontScale`, `nsh.verticalSizeClass`, `nsh.wakeCount` |
| modules/mod-extensions | UnsupportedModule | [imports] Cannot resolve 'nsh/extensions' from 'mod-extensions.tsx' |
| modules/mod-fps | InvalidImports | `nsh.fpsEnabled`, `nsh.setFpsEnabled` |
| modules/mod-fps-mode | InvalidImports | `nsh.setFpsMode` |
| modules/mod-haptics | UnsupportedModule | [imports] Cannot resolve 'nsh/mobile' from 'mod-haptics.tsx' |
| modules/mod-i18n | UnsupportedModule | [imports] Cannot resolve 'nsh/i18n' from 'mod-i18n.tsx' |
| modules/mod-input-modality | InvalidImports | `nsh.inputModality` |
| modules/mod-ios | UnsupportedModule | [imports] Cannot resolve 'nsh/mobile' from 'mod-ios.tsx' |
| modules/mod-mobile | UnsupportedModule | [imports] Cannot resolve 'nsh/mobile' from 'mod-mobile.tsx' |
| modules/mod-notifications | InvalidImports | `nsh.Notifications` |
| modules/mod-perf-stats | InvalidImports | `nsh.perfStats` |
| modules/mod-standard-access | UnsupportedModule | [imports] Cannot resolve 'net' from 'mod-standard-access.tsx' |
| modules/mod-updater | UnsupportedModule | [imports] Cannot resolve 'nsh/updater' from 'mod-updater.tsx' |
| modules/mod-url-scheme | InvalidImports | `nsh.UrlScheme` |
| modules/mod-web | UnsupportedModule | [imports] Cannot resolve 'nsh/web' from 'mod-web.tsx' |
| props/props-media-video | InvalidImports | `nsh.Video` |
| props/props-media-webview | InvalidImports | `nsh.WebView` |
| props/props-view-styling | UnsupportedModule | [imports] Cannot resolve 'nsh/mobile' from 'props-view-styling.tsx' |

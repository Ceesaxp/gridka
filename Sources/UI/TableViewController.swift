import AppKit

final class TableViewController: NSViewController {

    // MARK: - Properties

    private(set) var tableView: NSTableView!
    private var scrollView: NSScrollView!
    private(set) var statusBar: StatusBarView!
    private(set) var filterBar: FilterBarView!
    private(set) var searchBar: SearchBarView!
    private(set) var analysisBar: AnalysisToolbarView!
    private(set) var detailPane: DetailPaneView!
    private(set) var profilerSidebar: ProfilerSidebarView!
    private var splitView: NSSplitView!
    /// Outer horizontal split view: left = main content (splitView), right = profiler sidebar.
    private var outerSplitView: NSSplitView!

    /// Called when the user changes sort via column header clicks.
    var onSortChanged: (([SortColumn]) -> Void)?

    /// Called when the user adds or removes a filter via the filter bar UI.
    var onFiltersChanged: (([ColumnFilter]) -> Void)?

    /// Called when the search term changes (debounced). Empty string means cleared.
    var onSearchChanged: ((String) -> Void)?

    var fileSession: FileSession? {
        didSet {
            tableView?.reloadData()
            if let session = fileSession {
                filterBar?.updateFilters(session.viewState.filters)
            }
        }
    }

    /// Tracks page indices currently being fetched to avoid duplicate requests.
    private var fetchingPages: Set<Int> = []

    /// Last known first visible row — used to detect scroll direction.
    private var lastVisibleRow: Int = 0

    /// Holds a strong reference to the filter popover so it isn't deallocated while visible.
    private var activePopover: NSPopover?

    /// Set of column identifiers (names) that are currently hidden.
    private var hiddenColumns: Set<String> = []

    /// Flag to position the split view divider on first layout.
    private var needsInitialDividerPosition = true

    /// All column descriptors from the last configureColumns call (including hidden ones).
    private var allColumnDescriptors: [ColumnDescriptor] = []

    /// Currently selected cell coordinates for copy and detail pane.
    private(set) var selectedRow: Int = -1
    private(set) var selectedColumnName: String = ""

    /// Whether the detail pane is visible.
    private var isDetailPaneVisible = true

    /// Whether the profiler sidebar is visible.
    private(set) var isProfilerVisible = false

    /// Debounce work item for profiler queries when clicking rapidly between columns.
    private var profilerDebounceWorkItem: DispatchWorkItem?

    /// Currently highlighted cell view for visual feedback.
    private weak var highlightedCellView: NSView?

    /// The active inline edit text field, if any.
    private var editField: NSTextField?
    /// The row being edited.
    private var editingRow: Int = -1
    /// The column name being edited.
    private var editingColumnName: String = ""

    /// Called when a cell edit is committed. Parameters: (rowid, columnName, newValue, displayRow).
    var onCellEdited: ((Int64, String, String, Int) -> Void)?

    /// Called when a column is renamed via the header context menu. Parameters: (oldName, newName).
    var onColumnRenamed: ((String, String) -> Void)?

    /// Called when a column type is changed via the header context menu. Parameters: (columnName, newDuckDBType).
    var onColumnTypeChanged: ((String, String) -> Void)?

    /// Called when a column is deleted via the header context menu. Parameter: columnName.
    var onColumnDeleted: ((String) -> Void)?

    /// Called when a column is selected via header click. Parameter: columnName (nil to deselect).
    var onColumnSelected: ((String?) -> Void)?

    /// Called when 'Value Frequency...' is selected in the header context menu. Parameter: columnName.
    var onValueFrequency: ((String) -> Void)?

    /// Called when a sparkline is clicked in a column header. Parameter: columnName.
    /// This should select the column AND open the profiler sidebar.
    var onSparklineClicked: ((String) -> Void)?

    /// Called when an analysis feature button is toggled. Parameters: (feature, isActive).
    var onAnalysisFeatureToggled: ((AnalysisFeature, Bool) -> Void)?

    /// Called when 'Remove Computed Column' is selected from the header context menu.
    var onComputedColumnRemoved: ((String) -> Void)?

    /// Names of computed columns currently displayed.
    private var computedColumnNames: Set<String> = []

    /// Monotonic counter incremented in configureColumns(). Used by updateSparklines()
    /// to discard stale onSummariesComputed callbacks that arrive after a column reconfigure (US-103).
    private var columnConfigGeneration: Int = 0

    /// Tracks the previous sparkline setting to detect transitions in settingsDidChange.
    private var sparklinesWereEnabled: Bool = SettingsManager.shared.showSparklines

    /// Tracks the previous uppercase-headers setting to detect transitions in settingsDidChange.
    private var uppercaseHeadersWereEnabled: Bool = SettingsManager.shared.uppercaseColumnHeaders

    /// Font used for cell text, the in-place edit field and auto-fit width measurement.
    /// Refreshed from settings in updateFormattersFromSettings().
    private var currentCellFont: NSFont = TableViewController.cellFont(monospaced: SettingsManager.shared.useMonospacedFont)

    /// Set to `true` by `tearDown()`. Guards `updateSparklines()` and other UI-mutation
    /// paths so that queued main-thread callbacks arriving after teardown cannot repopulate
    /// header cell sparkline data on cells that are about to be deallocated. (US-003)
    private(set) var isTornDown = false

    /// Standard header height when sparklines are disabled.
    private static let standardHeaderHeight: CGFloat = 22

    /// Row number gutter view.
    private var rowNumberView: RowNumberView?
    /// Whether row numbers are visible.
    private(set) var isRowNumbersVisible = false
    private static let rowNumberGutterWidth: CGFloat = 50

    // MARK: - Number Formatters

    private var integerFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        f.usesGroupingSeparator = true
        return f
    }()

    private var floatFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        f.usesGroupingSeparator = true
        return f
    }()

    private var dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Input formatter to parse dates from DuckDB's ISO format.
    private static let isoDateParser: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    // MARK: - Lifecycle

    override func loadView() {
        // Use a frame-based container that manually lays out children.
        // This prevents Auto Layout constraints from propagating to the
        // window and causing it to resize based on content fitting size.
        let container = GridkaContainerView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))

        tableView = NSTableView()
        tableView.style = .plain
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsColumnReordering = true
        tableView.allowsColumnResizing = true
        tableView.allowsMultipleSelection = true
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.rowHeight = 20
        tableView.intercellSpacing = NSSize(width: 8, height: 2)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.setAccessibilityIdentifier("mainTableView")

        // Custom header view for double-click auto-fit
        let customHeader = AutoFitTableHeaderView(tableViewController: self)
        tableView.headerView = customHeader
        updateHeaderHeight()

        // Right-click menu for column headers
        let headerMenu = NSMenu()
        headerMenu.delegate = self
        customHeader.menu = headerMenu

        // Right-click context menu on table cells
        let cellMenu = NSMenu()
        cellMenu.delegate = self
        cellMenu.identifier = NSUserInterfaceItemIdentifier("cellContextMenu")
        tableView.menu = cellMenu

        // Single-click selects a row, then we track column via click
        tableView.target = self
        tableView.action = #selector(tableViewClicked(_:))
        tableView.doubleAction = #selector(tableViewDoubleClicked(_:))

        scrollView = GutterScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.setAccessibilityIdentifier("mainTableScrollView")

        filterBar = FilterBarView()
        filterBar.onFilterRemoved = { [weak self] removedFilter in
            self?.removeFilter(removedFilter)
        }

        searchBar = SearchBarView()
        searchBar.onSearchChanged = { [weak self] term in
            self?.onSearchChanged?(term)
        }
        searchBar.onNavigate = { [weak self] direction in
            self?.navigateMatch(direction: direction)
        }
        searchBar.onDismiss = { [weak self] in
            self?.view.window?.makeFirstResponder(self?.tableView)
        }

        analysisBar = AnalysisToolbarView()
        analysisBar.onFeatureToggled = { [weak self] feature, isActive in
            self?.onAnalysisFeatureToggled?(feature, isActive)
        }

        statusBar = StatusBarView()
        detailPane = DetailPaneView()
        profilerSidebar = ProfilerSidebarView()

        // Wire top values click-to-filter: clicking a value adds an equals filter
        profilerSidebar.topValuesView.onValueClicked = { [weak self] value in
            guard let self = self, let session = self.fileSession,
                  let selectedCol = session.viewState.selectedColumn else { return }
            // Replace any existing filter for this column with the new equals filter
            var filters = session.viewState.filters
            filters.removeAll { $0.column == selectedCol }
            filters.append(ColumnFilter(column: selectedCol, operator: .equals, value: .string(value)))
            self.onFiltersChanged?(filters)
        }

        // Wire "Show full frequency" link — routes through onValueFrequency callback
        profilerSidebar.topValuesView.onShowFullFrequency = { [weak self] in
            guard let self = self, let session = self.fileSession,
                  let selectedCol = session.viewState.selectedColumn else { return }
            self.onValueFrequency?(selectedCol)
        }

        // Inner split view: top = scroll view with table, bottom = detail pane
        splitView = NSSplitView()
        splitView.isVertical = false
        splitView.dividerStyle = .thin

        splitView.addSubview(scrollView)
        splitView.addSubview(detailPane)
        splitView.adjustSubviews()
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        splitView.setHoldingPriority(.defaultHigh, forSubviewAt: 1)
        splitView.delegate = self

        // Outer split view: left = main content (splitView), right = profiler sidebar
        outerSplitView = NSSplitView()
        outerSplitView.isVertical = true
        outerSplitView.dividerStyle = .thin
        outerSplitView.identifier = NSUserInterfaceItemIdentifier("outerSplitView")
        outerSplitView.addSubview(splitView)
        outerSplitView.addSubview(profilerSidebar)
        outerSplitView.adjustSubviews()
        outerSplitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        outerSplitView.setHoldingPriority(.defaultHigh, forSubviewAt: 1)
        outerSplitView.delegate = self

        // Profiler sidebar starts hidden
        profilerSidebar.isHidden = true

        // Add children to container — GridkaContainerView handles layout.
        // Order matters for z-ordering: bars are added last so they draw
        // on top of the split view when they become visible.
        container.filterBar = filterBar
        container.searchBar = searchBar
        container.analysisBar = analysisBar
        container.splitView = outerSplitView
        container.statusBar = statusBar
        container.addSubview(outerSplitView)
        container.addSubview(statusBar)
        container.addSubview(filterBar)
        container.addSubview(searchBar)
        container.addSubview(analysisBar)

        self.view = container

        // Observe scroll position changes for pre-fetching
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scrollViewBoundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )

        // Observe settings changes to update formatters
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsDidChange(_:)),
            name: SettingsManager.settingsChangedNotification,
            object: nil
        )
        updateFormattersFromSettings()

        // Restore analysis toolbar visibility from persisted settings
        if SettingsManager.shared.analysisToolbarVisible {
            analysisBar.setVisible(true)
        }

        // Restore profiler sidebar visibility from persisted settings
        if SettingsManager.shared.profilerSidebarVisible {
            showProfilerSidebar(animated: false)
            analysisBar.setFeatureActive(.profiler, active: true)
        }
    }

    @objc private func settingsDidChange(_ notification: Notification) {
        guard !isTornDown else { return }
        updateFormattersFromSettings()
        reloadVisibleRows()

        let uppercaseHeaders = SettingsManager.shared.uppercaseColumnHeaders
        if uppercaseHeaders != uppercaseHeadersWereEnabled {
            uppercaseHeadersWereEnabled = uppercaseHeaders
            refreshHeaderTitles()
        }

        let sparklinesEnabled = SettingsManager.shared.showSparklines
        if sparklinesEnabled != sparklinesWereEnabled {
            sparklinesWereEnabled = sparklinesEnabled
            if sparklinesEnabled {
                updateHeaderHeight()
                fileSession?.computeColumnSummaries()
            } else {
                for col in tableView.tableColumns {
                    (col.headerCell as? SparklineHeaderCell)?.clearSummary()
                }
                updateHeaderHeight()
            }
        }
    }

    private func updateFormattersFromSettings() {
        let settings = SettingsManager.shared

        integerFormatter.usesGroupingSeparator = settings.useThousandsSeparator
        floatFormatter.usesGroupingSeparator = settings.useThousandsSeparator

        if settings.useDecimalComma {
            let locale = Locale(identifier: "de_DE")
            integerFormatter.locale = locale
            floatFormatter.locale = locale
        } else {
            let locale = Locale(identifier: "en_US")
            integerFormatter.locale = locale
            floatFormatter.locale = locale
        }

        dateFormatter.dateFormat = settings.dateFormat.rawValue

        currentCellFont = Self.cellFont(monospaced: settings.useMonospacedFont)
    }

    // MARK: - Display Helpers

    /// Returns the text shown in a column header for the given column name.
    static func headerDisplayTitle(for name: String, uppercase: Bool) -> String {
        uppercase ? name.uppercased() : name
    }

    /// Returns the font used for table cell text.
    static func cellFont(monospaced: Bool) -> NSFont {
        let size = NSFont.smallSystemFontSize
        return monospaced
            ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
            : NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
    }

    /// Header title for a column name according to the current settings.
    private func headerTitle(for name: String) -> String {
        Self.headerDisplayTitle(for: name, uppercase: SettingsManager.shared.uppercaseColumnHeaders)
    }

    /// Rebuilds header titles for all columns (plain and attributed, including
    /// computed-column, sort and selection variants) without reloading data.
    private func refreshHeaderTitles() {
        for tableColumn in tableView.tableColumns {
            tableColumn.title = headerTitle(for: tableColumn.identifier.rawValue)
        }
        updateSortIndicators()
        tableView.headerView?.needsDisplay = true
    }

    private func updateHeaderHeight() {
        let height: CGFloat = SettingsManager.shared.showSparklines
            ? SparklineHeaderCell.totalHeaderHeight
            : Self.standardHeaderHeight
        tableView.headerView?.frame.size.height = height
        tableView.tile()
        tableView.headerView?.needsDisplay = true
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if needsInitialDividerPosition {
            let h = splitView.bounds.height
            if h > 120 {
                needsInitialDividerPosition = false
                // Dispatch async so that the position is set after all pending
                // layout passes complete — avoids being undone by a subsequent
                // resizeSubviews triggered by the container frame assignment.
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.splitView.setPosition(h - 120, ofDividerAt: 0)
                }
            }
        }
        repositionRowNumberView()
    }

    /// Disconnects all delegate/dataSource/target pointers so the view hierarchy
    /// can be torn down safely after the TVC is released.
    ///
    /// **Idempotent** — safe to call more than once. The `isTornDown` flag prevents
    /// double-cleanup and also blocks `updateSparklines()` from repopulating header
    /// cells after teardown has started. (US-003)
    func tearDown() {
        guard !isTornDown else { return }
        isTornDown = true

        NotificationCenter.default.removeObserver(self)
        cancelEdit()

        // Invalidate summaries on the session FIRST — this bumps the generation
        // counter so any in-flight queryQueue computation will discard its results
        // rather than dispatching a stale onSummariesComputed callback. (US-003)
        fileSession?.invalidateColumnSummaries()

        // Clear sparkline summaries from all header cells before the table view
        // is released — prevents dangling ColumnSummary pointers during dealloc.
        for col in tableView.tableColumns {
            (col.headerCell as? SparklineHeaderCell)?.clearSummary()
        }

        tableView.dataSource = nil
        tableView.delegate = nil
        tableView.target = nil
        tableView.doubleAction = nil
        tableView.action = nil
        tableView.menu?.delegate = nil
        tableView.headerView?.menu?.delegate = nil
        splitView.delegate = nil
        outerSplitView.delegate = nil
        fileSession = nil
        view.removeFromSuperview()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Column Configuration

    func configureColumns(_ columns: [ColumnDescriptor]) {
        guard !isTornDown else { return }

        // Remember all descriptors (excluding _gridka_rowid) for hide/show management
        allColumnDescriptors = columns.filter { $0.name != "_gridka_rowid" }

        // Bump column configuration generation so in-flight sparkline updates are discarded (US-103)
        columnConfigGeneration += 1

        // Clear sparkline data on old header cells before removal to prevent stale draws
        // during header cell teardown/deallocation (US-103).
        for col in tableView.tableColumns {
            (col.headerCell as? SparklineHeaderCell)?.clearSummary()
        }

        // Remove existing columns
        while let col = tableView.tableColumns.last {
            tableView.removeTableColumn(col)
        }

        // Clear computed column tracking — will be repopulated from current ViewState below
        computedColumnNames.removeAll()

        for descriptor in allColumnDescriptors {
            // Skip hidden columns
            if hiddenColumns.contains(descriptor.name) { continue }
            tableView.addTableColumn(makeTableColumn(for: descriptor))
        }

        // Re-add any computed columns from current ViewState
        if let session = fileSession {
            for cc in session.viewState.computedColumns {
                let col = makeComputedTableColumn(name: cc.name)
                tableView.addTableColumn(col)
                computedColumnNames.insert(cc.name)
            }
        }

        tableView.reloadData()
    }

    /// Adds a computed column to the table as the rightmost column.
    func addComputedColumn(name: String) {
        let col = makeComputedTableColumn(name: name)
        tableView.addTableColumn(col)
        computedColumnNames.insert(name)
        tableView.reloadData()
    }

    /// Removes a computed column from the table display.
    func removeComputedColumn(name: String) {
        if let col = tableView.tableColumns.first(where: { $0.identifier.rawValue == name }) {
            // Clear sparkline data before removal (US-103)
            (col.headerCell as? SparklineHeaderCell)?.clearSummary()
            tableView.removeTableColumn(col)
        }
        computedColumnNames.remove(name)
        tableView.reloadData()
    }

    /// Creates an NSTableColumn for a computed column with formula indicator.
    private func makeComputedTableColumn(name: String) -> NSTableColumn {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(name))
        column.title = headerTitle(for: name)
        column.width = max((name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]).width + 50, 100)
        column.minWidth = 50
        column.maxWidth = 2000
        column.headerToolTip = "Computed column"

        let sparklineCell = SparklineHeaderCell()
        column.headerCell = sparklineCell

        // Style with formula indicator (ƒ prefix)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .left
        paragraphStyle.lineBreakMode = .byTruncatingTail

        let result = NSMutableAttributedString()

        // Formula indicator icon
        let formulaStr = NSAttributedString(string: "\u{0192} ", attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold),
            .foregroundColor: NSColor.systemPurple,
        ])
        result.append(formulaStr)

        // Column name (italic)
        result.append(NSAttributedString(string: headerTitle(for: name)))

        result.addAttributes([
            .font: NSFontManager.shared.convert(NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), toHaveTrait: .italicFontMask),
            .paragraphStyle: paragraphStyle,
        ], range: NSRange(location: 0, length: result.length))

        // Re-apply formula indicator style (italic overrides it)
        result.addAttributes([
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold),
            .foregroundColor: NSColor.systemPurple,
        ], range: NSRange(location: 0, length: 2))

        column.headerCell.attributedStringValue = result
        return column
    }

    // MARK: - Reload Helpers

    func reloadVisibleRows() {
        tableView.reloadData()
    }

    func reloadRows(_ rows: IndexSet, columns: IndexSet) {
        let currentRowCount = tableView.numberOfRows
        let clamped = rows.filteredIndexSet(includeInteger: { $0 < currentRowCount })
        guard !clamped.isEmpty else { return }
        tableView.reloadData(forRowIndexes: clamped, columnIndexes: columns)
    }

    // MARK: - Sort Indicator Updates

    /// Updates column header titles to reflect current sort and selection state.
    func updateSortIndicators() {
        guard let session = fileSession else { return }
        let sortColumns = session.viewState.sortColumns
        let isMultiSort = sortColumns.count > 1
        let selectedColumn = session.viewState.selectedColumn

        for tableColumn in tableView.tableColumns {
            let columnName = tableColumn.identifier.rawValue

            var sortSuffix = ""
            if let sortIndex = sortColumns.firstIndex(where: { $0.column == columnName }) {
                let sort = sortColumns[sortIndex]
                let arrow = sort.direction == .ascending ? "\u{25B2}" : "\u{25BC}"
                if isMultiSort {
                    sortSuffix = "\(sortIndex + 1)\(arrow)"
                } else {
                    sortSuffix = arrow
                }
            }

            let isSelected = (columnName == selectedColumn)

            if computedColumnNames.contains(columnName) {
                // Re-style computed column header (preserving formula indicator)
                styleComputedHeaderCell(tableColumn.headerCell, name: columnName, sortSuffix: sortSuffix, isSelected: isSelected)
            } else if let descriptor = session.columns.first(where: { $0.name == columnName }) {
                styleHeaderCell(tableColumn.headerCell, descriptor: descriptor, sortSuffix: sortSuffix, isSelected: isSelected)
            }
        }
    }

    /// Updates sparkline data on all column header cells from cached column summaries.
    /// Called when column summaries finish computing (via onSummariesComputed callback).
    ///
    /// Guards against stale callbacks: captures columnConfigGeneration before iterating
    /// and aborts if it changed (meaning configureColumns was called during iteration,
    /// which would have cleared and replaced all header cells). (US-103)
    func updateSparklines() {
        guard !isTornDown else { return }
        guard SettingsManager.shared.showSparklines else { return }
        guard let session = fileSession else { return }
        let generation = columnConfigGeneration
        for tableColumn in tableView.tableColumns {
            // Abort if columns were reconfigured since we started iterating
            guard columnConfigGeneration == generation else { return }
            let columnName = tableColumn.identifier.rawValue
            if let sparklineCell = tableColumn.headerCell as? SparklineHeaderCell {
                sparklineCell.columnSummary = session.columnSummaries[columnName]
            }
        }
        // Final check before marking header for redisplay
        guard columnConfigGeneration == generation else { return }
        tableView.headerView?.needsDisplay = true
    }

    /// Called by AutoFitTableHeaderView when the user clicks on the sort indicator area
    /// of a sorted column header. Triggers sort cycling without requiring the Option key.
    func handleSortIndicatorClick(columnIndex: Int, event: NSEvent) {
        guard let session = fileSession, session.isFullyLoaded else { return }
        guard columnIndex >= 0, columnIndex < tableView.tableColumns.count else { return }

        let columnName = tableView.tableColumns[columnIndex].identifier.rawValue
        var sortColumns = session.viewState.sortColumns
        let isShiftHeld = event.modifierFlags.contains(.shift)

        if let existingIndex = sortColumns.firstIndex(where: { $0.column == columnName }) {
            let current = sortColumns[existingIndex]
            switch current.direction {
            case .ascending:
                sortColumns[existingIndex] = SortColumn(column: columnName, direction: .descending)
            case .descending:
                sortColumns.remove(at: existingIndex)
            }
        } else {
            if isShiftHeld {
                sortColumns.append(SortColumn(column: columnName, direction: .ascending))
            } else {
                sortColumns = [SortColumn(column: columnName, direction: .ascending)]
            }
        }

        onSortChanged?(sortColumns)
    }

    /// Called when the user clicks in the sparkline area (lower ~16pt) of a column header.
    /// Selects the column and opens the profiler sidebar if not already open.
    func handleSparklineClick(columnIndex: Int) {
        guard let session = fileSession, session.isFullyLoaded else { return }
        guard columnIndex >= 0, columnIndex < tableView.tableColumns.count else { return }

        let columnName = tableView.tableColumns[columnIndex].identifier.rawValue
        onSparklineClicked?(columnName)
    }

    // MARK: - Filter Management

    func updateFilterBar() {
        guard let session = fileSession else { return }
        filterBar.updateFilters(session.viewState.filters)
    }

    private func removeFilter(_ filter: ColumnFilter) {
        guard let session = fileSession else { return }
        var filters = session.viewState.filters
        filters.removeAll { $0 == filter }
        onFiltersChanged?(filters)
    }

    private func showFilterPopover(for column: ColumnDescriptor, relativeTo positioningRect: NSRect, of positioningView: NSView) {
        let popoverVC = FilterPopoverViewController(column: column)
        popoverVC.onApply = { [weak self] newFilter in
            self?.addFilter(newFilter)
        }

        let popover = NSPopover()
        popover.contentViewController = popoverVC
        popover.behavior = .transient
        popoverVC.popover = popover
        popover.show(relativeTo: positioningRect, of: positioningView, preferredEdge: .maxY)
        activePopover = popover
    }

    private func addFilter(_ filter: ColumnFilter) {
        guard let session = fileSession else { return }
        var filters = session.viewState.filters
        filters.append(filter)
        onFiltersChanged?(filters)
    }

    // MARK: - Search

    /// Toggles search bar visibility. Called by ⌘F.
    func toggleSearchBar() {
        if searchBar.isVisible {
            searchBar.dismiss()
        } else {
            searchBar.show()
        }
    }

    /// Navigates to the next or previous match row. Direction is +1 or -1.
    private func navigateMatch(direction: Int) {
        guard let session = fileSession else { return }
        let totalRows = session.viewState.totalFilteredRows
        guard totalRows > 0 else { return }

        let visibleRange = tableView.rows(in: tableView.visibleRect)
        let currentRow = max(0, visibleRange.location)

        var targetRow: Int
        if direction > 0 {
            // Next: move one page down from current visible row
            targetRow = currentRow + visibleRange.length
            if targetRow >= totalRows { targetRow = 0 }
        } else {
            // Previous: move one page up
            targetRow = currentRow - visibleRange.length
            if targetRow < 0 { targetRow = max(0, totalRows - visibleRange.length) }
        }

        tableView.scrollRowToVisible(targetRow)
    }

    // MARK: - Row Numbers

    func toggleRowNumbers() {
        isRowNumbersVisible.toggle()
        if isRowNumbersVisible {
            showRowNumbers()
        } else {
            hideRowNumbers()
        }
    }

    private func showRowNumbers() {
        let gutterWidth = TableViewController.rowNumberGutterWidth
        let gutterScrollView = scrollView as! GutterScrollView
        gutterScrollView.gutterWidth = gutterWidth

        let rnView = RowNumberView(frame: .zero)
        rnView.tableView = tableView
        rnView.onRowClicked = { [weak self] row in
            self?.tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        scrollView.addSubview(rnView)
        rowNumberView = rnView
        repositionRowNumberView()
        rnView.updateVisibleRows()
    }

    /// Repositions the row number gutter to cover the content area of the scroll view
    /// (below the header). Called after any layout change (toolbar toggle, header resize, etc.).
    private func repositionRowNumberView() {
        guard let rnView = rowNumberView else { return }
        let clipFrame = scrollView.contentView.frame
        let gutterWidth = TableViewController.rowNumberGutterWidth
        rnView.frame = NSRect(
            x: clipFrame.origin.x - gutterWidth,
            y: clipFrame.origin.y,
            width: gutterWidth,
            height: clipFrame.height
        )
    }

    private func hideRowNumbers() {
        (scrollView as! GutterScrollView).gutterWidth = 0
        rowNumberView?.removeFromSuperview()
        rowNumberView = nil
    }

    // MARK: - Scroll Pre-fetching

    @objc private func scrollViewBoundsDidChange(_ notification: Notification) {
        // Dismiss any active inline edit when scrolling
        if editField != nil {
            cancelEdit()
        }
        clearHighlightIfNeeded()
        if isRowNumbersVisible {
            rowNumberView?.updateVisibleRows()
        }
        guard let session = fileSession, session.isFullyLoaded else { return }

        let visibleRange = tableView.rows(in: tableView.visibleRect)
        guard visibleRange.length > 0 else { return }
        let firstVisibleRow = max(0, visibleRange.location)

        // Detect scroll direction
        let scrollingDown = firstVisibleRow >= lastVisibleRow
        lastVisibleRow = firstVisibleRow

        // Determine the page index of the last visible row
        let lastVisibleRow = firstVisibleRow + visibleRange.length - 1
        let currentPageStart = session.rowCache.pageIndex(forRow: firstVisibleRow)
        let currentPageEnd = session.rowCache.pageIndex(forRow: lastVisibleRow)

        // Pre-fetch 2 pages ahead in the scroll direction
        if scrollingDown {
            for offset in 1...2 {
                let pageIndex = currentPageEnd + offset
                let pageStart = pageIndex * RowCache.pageSize
                guard pageStart < session.viewState.totalFilteredRows else { break }
                prefetchPage(pageIndex)
            }
        } else {
            for offset in 1...2 {
                let pageIndex = currentPageStart - offset
                guard pageIndex >= 0 else { break }
                prefetchPage(pageIndex)
            }
        }
    }

    private func prefetchPage(_ pageIndex: Int) {
        guard let session = fileSession else { return }
        guard !fetchingPages.contains(pageIndex) else { return }
        guard !session.rowCache.hasPage(pageIndex) else { return }

        let startRow = pageIndex * RowCache.pageSize
        guard startRow < session.viewState.totalFilteredRows else { return }
        requestPageFetch(forRow: startRow)
    }

    // MARK: - Detail Pane

    /// Toggles detail pane visibility.
    func toggleDetailPane() {
        isDetailPaneVisible.toggle()
        if isDetailPaneVisible {
            splitView.arrangedSubviews[1].isHidden = false
            splitView.setPosition(splitView.bounds.height - 120, ofDividerAt: 0)
        } else {
            splitView.arrangedSubviews[1].isHidden = true
        }
    }

    func toggleAnalysisToolbar() {
        let newVisible = !analysisBar.isToolbarVisible
        analysisBar.setVisible(newVisible)
        SettingsManager.shared.analysisToolbarVisible = newVisible
    }

    // MARK: - Profiler Sidebar

    /// Toggles the profiler sidebar visibility.
    func toggleProfilerSidebar() {
        if isProfilerVisible {
            hideProfilerSidebar(animated: true)
        } else {
            showProfilerSidebar(animated: true)
        }
        SettingsManager.shared.profilerSidebarVisible = isProfilerVisible
        // Sync the analysis toolbar Profiler button state
        analysisBar.setFeatureActive(.profiler, active: isProfilerVisible)
    }

    /// Shows the profiler sidebar with optional animation.
    private func showProfilerSidebar(animated: Bool) {
        guard !isProfilerVisible else { return }
        isProfilerVisible = true
        profilerSidebar.isHidden = false
        outerSplitView.adjustSubviews()

        let targetPosition = max(outerSplitView.bounds.width - 300, 240)
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                outerSplitView.animator().setPosition(targetPosition, ofDividerAt: 0)
            }
        } else {
            outerSplitView.setPosition(targetPosition, ofDividerAt: 0)
        }

        // Update the profiler content for current selection
        updateProfilerSidebar()
    }

    /// Hides the profiler sidebar with optional animation.
    private func hideProfilerSidebar(animated: Bool) {
        guard isProfilerVisible else { return }
        isProfilerVisible = false

        if animated {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.2
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                outerSplitView.animator().setPosition(outerSplitView.bounds.width, ofDividerAt: 0)
            }, completionHandler: { [weak self] in
                guard let self = self, !self.isProfilerVisible else { return }
                self.profilerSidebar.isHidden = true
                self.outerSplitView.adjustSubviews()
            })
        } else {
            profilerSidebar.isHidden = true
            outerSplitView.adjustSubviews()
        }
    }

    /// Updates profiler sidebar to reflect the currently selected column.
    /// Triggers a debounced profiler query (200ms) to fetch overview stats.
    func updateProfilerSidebar() {
        guard isProfilerVisible else { return }
        guard let session = fileSession,
              let selectedCol = session.viewState.selectedColumn,
              let descriptor = session.columns.first(where: { $0.name == selectedCol }) else {
            profilerSidebar.showPlaceholder()
            // Cancel any pending profiler queries
            profilerDebounceWorkItem?.cancel()
            fileSession?.invalidateProfilerQueries()
            return
        }

        // Update header immediately
        profilerSidebar.showColumn(name: descriptor.name, typeName: duckDBTypeName(for: descriptor))

        // Invalidate any in-flight profiler query immediately so stale results
        // from the previous column are discarded even if they arrive during
        // the debounce window before the new query fires.
        profilerDebounceWorkItem?.cancel()
        session.invalidateProfilerQueries()
        let columnName = selectedCol
        let columnType = descriptor.duckDBType
        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self, let session = self.fileSession else { return }
            session.fetchOverviewStats(columnName: columnName) { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .success(let stats):
                    self.profilerSidebar.updateOverviewStats(
                        totalRows: stats.totalRows,
                        uniqueCount: stats.uniqueCount,
                        nullCount: stats.nullCount,
                        emptyCount: stats.emptyCount
                    )
                    // Chain: fetch distribution after overview (needs uniqueCount)
                    session.fetchDistribution(
                        columnName: columnName,
                        columnType: columnType,
                        uniqueCount: stats.uniqueCount
                    ) { [weak self] distResult in
                        guard let self = self else { return }
                        if case .success(let data) = distResult {
                            let bars = data.bars.map {
                                HistogramView.Bar(label: $0.label, count: $0.count, detail: $0.detail)
                            }
                            self.profilerSidebar.updateDistribution(
                                bars: bars,
                                minLabel: data.minLabel,
                                maxLabel: data.maxLabel,
                                trailingNote: data.trailingNote
                            )
                        }
                    }
                    // Chain: fetch descriptive statistics for numeric columns only
                    let isNumeric = columnType == .integer || columnType == .bigint ||
                                    columnType == .float || columnType == .double
                    if isNumeric {
                        let isInt = columnType == .integer || columnType == .bigint
                        session.fetchDescriptiveStats(columnName: columnName) { [weak self] statsResult in
                            guard let self = self else { return }
                            if case .success(let ds) = statsResult {
                                self.profilerSidebar.updateDescriptiveStats(
                                    min: ds.min, max: ds.max,
                                    mean: ds.mean, median: ds.median,
                                    stdDev: ds.stdDev, q1: ds.q1, q3: ds.q3, iqr: ds.iqr,
                                    isInteger: isInt
                                )
                            }
                        }
                    } else {
                        self.profilerSidebar.hideStatisticsSection()
                    }
                    // Chain: fetch top values after overview (needs totalRows, nullCount, uniqueCount)
                    session.fetchTopValues(
                        columnName: columnName,
                        totalRows: stats.totalRows,
                        nullCount: stats.nullCount,
                        uniqueCount: stats.uniqueCount
                    ) { [weak self] tvResult in
                        guard let self = self else { return }
                        if case .success(let data) = tvResult {
                            if data.isAllNull {
                                self.profilerSidebar.hideTopValuesSection()
                            } else if data.isAllUnique {
                                self.profilerSidebar.showAllUniqueMessage(uniqueCount: data.uniqueCount)
                            } else {
                                let viewRows = data.rows.map {
                                    TopValuesView.ValueRow(value: $0.value, count: $0.count, percentage: $0.percentage)
                                }
                                self.profilerSidebar.updateTopValues(rows: viewRows)
                            }
                        }
                    }
                case .failure:
                    // Query failed — keep loading state (may have been cancelled)
                    break
                }
            }
        }
        profilerDebounceWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: workItem)
    }

    func updateDetailPane() {
        guard let session = fileSession,
              selectedRow >= 0,
              !selectedColumnName.isEmpty else {
            detailPane.showEmpty()
            return
        }

        let descriptor = session.columns.first(where: { $0.name == selectedColumnName })
        let typeStr = typeLabel(for: descriptor?.displayType ?? .unknown)

        if let value = session.rowCache.value(forRow: selectedRow, columnName: selectedColumnName) {
            detailPane.update(columnName: selectedColumnName, dataType: typeStr, value: value)
        } else {
            detailPane.update(columnName: selectedColumnName, dataType: typeStr, value: .null)
            requestPageFetch(forRow: selectedRow)
        }
    }

    // MARK: - Cell Selection

    @objc private func tableViewClicked(_ sender: Any?) {
        let clickedRow = tableView.clickedRow
        let clickedCol = tableView.clickedColumn

        guard clickedRow >= 0, clickedCol >= 0, clickedCol < tableView.numberOfColumns else { return }

        // Dismiss any active edit if the click is outside the editing cell
        if editField != nil {
            cancelEdit()
        }

        selectedRow = clickedRow
        selectedColumnName = tableView.tableColumns[clickedCol].identifier.rawValue
        updateCellHighlight(row: clickedRow, column: clickedCol)
        updateDetailPane()
        statusBar.updateCellLocation(row: clickedRow, columnName: selectedColumnName)

        if let event = NSApp.currentEvent,
           GridCellTextField.shouldOpenLink(clickCount: event.clickCount, modifierFlags: event.modifierFlags),
           let cell = tableView.view(atColumn: clickedCol, row: clickedRow, makeIfNecessary: false) as? GridCellTextField,
           let url = cell.linkURL,
           cell.isLink(at: cell.convert(event.locationInWindow, from: nil)) {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func tableViewDoubleClicked(_ sender: Any?) {
        let clickedRow = tableView.clickedRow
        let clickedCol = tableView.clickedColumn

        guard clickedRow >= 0, clickedCol >= 0, clickedCol < tableView.numberOfColumns else { return }
        guard let session = fileSession, session.isFullyLoaded else { return }

        if let event = NSApp.currentEvent,
           GridCellTextField.shouldSuppressEditingForLink(
               clickCount: event.clickCount,
               modifierFlags: event.modifierFlags
           ),
           let cell = tableView.view(atColumn: clickedCol, row: clickedRow, makeIfNecessary: false) as? GridCellTextField,
           cell.isLink(at: cell.convert(event.locationInWindow, from: nil)) {
            return
        }

        let columnName = tableView.tableColumns[clickedCol].identifier.rawValue

        // Don't allow editing the _gridka_rowid column or computed columns
        guard columnName != "_gridka_rowid" else { return }
        guard !computedColumnNames.contains(columnName) else { return }

        beginEditing(row: clickedRow, column: clickedCol, columnName: columnName)
    }

    // MARK: - Inline Cell Editing

    /// Public entry point for starting inline editing on a specific cell.
    /// Called by AppDelegate after adding a new row to auto-enter edit mode.
    func beginEditingCell(row: Int, column: Int, columnName: String) {
        beginEditing(row: row, column: column, columnName: columnName)
    }

    private func beginEditing(row: Int, column: Int, columnName: String) {
        // Cancel any existing edit
        cancelEdit()

        guard let session = fileSession else { return }

        // Summary tabs are read-only — don't allow inline editing
        guard !session.isSummarySession else { return }

        // Get the raw value for pre-populating the edit field
        let rawValue: String
        if let value = session.rowCache.value(forRow: row, columnName: columnName) {
            switch value {
            case .null:
                rawValue = ""
            default:
                rawValue = value.description
            }
        } else {
            // Cache miss — can't edit without data
            return
        }

        editingRow = row
        editingColumnName = columnName

        // Get the cell frame in table view coordinates
        let cellFrame = tableView.frameOfCell(atColumn: column, row: row)

        // Create edit field
        let field = NSTextField()
        field.stringValue = rawValue
        field.isBordered = false
        field.drawsBackground = true
        field.backgroundColor = .controlBackgroundColor
        field.font = currentCellFont
        field.isEditable = true
        field.isSelectable = true
        field.focusRingType = .exterior
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = self
        field.frame = cellFrame

        // Match alignment with the cell
        let descriptor = session.columns.first(where: { $0.name == columnName })
        let isNumeric = descriptor?.displayType == .integer || descriptor?.displayType == .float
        field.alignment = isNumeric ? .right : .left

        tableView.addSubview(field)
        field.selectText(nil)
        view.window?.makeFirstResponder(field)

        editField = field
    }

    private func commitEdit() {
        guard let field = editField, let session = fileSession else { return }
        let newValue = field.stringValue
        let columnName = editingColumnName
        let displayRow = editingRow

        // Get the _gridka_rowid for this row
        guard let rowidValue = session.rowCache.value(forRow: displayRow, columnName: "_gridka_rowid"),
              case .integer(let rowid) = rowidValue else {
            cancelEdit()
            return
        }

        // Remove the edit field
        field.removeFromSuperview()
        editField = nil
        editingRow = -1
        editingColumnName = ""

        // Fire the callback to perform the UPDATE
        onCellEdited?(rowid, columnName, newValue, displayRow)
    }

    func cancelEdit() {
        guard let field = editField else { return }
        field.removeFromSuperview()
        editField = nil
        editingRow = -1
        editingColumnName = ""
    }

    /// Direction for Tab/Shift+Tab cell navigation.
    private enum EditMoveDirection {
        case forward
        case backward
    }

    /// Commits the current edit and moves to the next/previous editable cell.
    private func commitEditAndMove(direction: EditMoveDirection) {
        guard editField != nil, let session = fileSession else { return }

        let currentRow = editingRow
        let currentColumnName = editingColumnName

        // Commit the current edit
        commitEdit()

        // Find the current column index in the table view
        guard let colIndex = tableView.tableColumns.firstIndex(where: { $0.identifier.rawValue == currentColumnName }) else { return }

        let columnCount = tableView.numberOfColumns
        let rowCount = session.viewState.totalFilteredRows
        guard columnCount > 0, rowCount > 0 else { return }

        // Build list of editable column indices (skip _gridka_rowid and computed columns)
        let editableColumns: [Int] = (0..<columnCount).filter { i in
            let name = tableView.tableColumns[i].identifier.rawValue
            return name != "_gridka_rowid" && !computedColumnNames.contains(name)
        }
        guard !editableColumns.isEmpty else { return }

        // Find position in editable columns list
        guard let editableIndex = editableColumns.firstIndex(of: colIndex) else { return }

        var nextRow = currentRow
        var nextEditableIndex = editableIndex

        switch direction {
        case .forward:
            nextEditableIndex += 1
            if nextEditableIndex >= editableColumns.count {
                // Wrap to first editable column of next row
                nextEditableIndex = 0
                nextRow += 1
                if nextRow >= rowCount { return } // At the very end, stop
            }
        case .backward:
            nextEditableIndex -= 1
            if nextEditableIndex < 0 {
                // Wrap to last editable column of previous row
                nextEditableIndex = editableColumns.count - 1
                nextRow -= 1
                if nextRow < 0 { return } // At the very beginning, stop
            }
        }

        let nextCol = editableColumns[nextEditableIndex]
        let nextColumnName = tableView.tableColumns[nextCol].identifier.rawValue

        // Scroll to make the target cell visible
        tableView.scrollRowToVisible(nextRow)
        tableView.scrollColumnToVisible(nextCol)

        // Begin editing the next cell (dispatch to let the scroll settle)
        DispatchQueue.main.async { [weak self] in
            self?.beginEditing(row: nextRow, column: nextCol, columnName: nextColumnName)
        }
    }

    private func updateCellHighlight(row: Int, column: Int) {
        // Clear previous highlight
        if let prev = highlightedCellView {
            prev.layer?.borderWidth = 0
            prev.layer?.borderColor = nil
        }

        // Apply new highlight — use a border so it's visible over row selection
        guard let cellView = tableView.view(atColumn: column, row: row, makeIfNecessary: false) else { return }
        cellView.wantsLayer = true
        cellView.layer?.borderWidth = 2
        cellView.layer?.borderColor = NSColor.controlAccentColor.cgColor
        highlightedCellView = cellView
    }

    /// Clears highlight when the highlighted cell is scrolled out of view.
    func clearHighlightIfNeeded() {
        if let prev = highlightedCellView {
            prev.layer?.borderWidth = 0
            prev.layer?.borderColor = nil
            highlightedCellView = nil
        }
    }

    // MARK: - Copy Operations

    /// Returns the plain text value of the selected cell, or nil if nothing is selected.
    func selectedCellText() -> String? {
        guard let session = fileSession, selectedRow >= 0, !selectedColumnName.isEmpty else { return nil }
        guard let value = session.rowCache.value(forRow: selectedRow, columnName: selectedColumnName) else { return nil }
        return value.description
    }

    /// Returns all values in the selected row as tab-separated text.
    func selectedRowText(withHeaders: Bool) -> String? {
        guard let session = fileSession, selectedRow >= 0 else { return nil }
        let visibleColumns = tableView.tableColumns.map { $0.identifier.rawValue }

        var lines: [String] = []
        if withHeaders {
            lines.append(visibleColumns.joined(separator: "\t"))
        }

        let values = visibleColumns.map { colName -> String in
            if let value = session.rowCache.value(forRow: selectedRow, columnName: colName) {
                return value.description
            }
            return ""
        }
        lines.append(values.joined(separator: "\t"))
        return lines.joined(separator: "\n")
    }

    /// Returns all visible values in the selected column as newline-separated text.
    func selectedColumnText() -> String? {
        guard let session = fileSession, !selectedColumnName.isEmpty else { return nil }
        let visibleRange = tableView.rows(in: tableView.visibleRect)
        guard visibleRange.length > 0 else { return nil }

        var values: [String] = []
        for row in visibleRange.location..<(visibleRange.location + visibleRange.length) {
            guard row >= 0, row < session.viewState.totalFilteredRows else { continue }
            if let value = session.rowCache.value(forRow: row, columnName: selectedColumnName) {
                values.append(value.description)
            } else {
                values.append("")
            }
        }
        return values.joined(separator: "\n")
    }

    /// Names of the data columns as displayed, left to right. Hidden columns are not
    /// in the table, and the synthetic row id is never part of what the user copies.
    var displayedColumnNames: [String] {
        return tableView.tableColumns
            .map { $0.identifier.rawValue }
            .filter { $0 != "_gridka_rowid" }
    }

    /// True while an inline cell edit is in progress. Grid-wide commands
    /// (copy row/column, delete rows) stand down so their key equivalents fall
    /// through to the field editor — ⌘⌫ in particular means "delete to start of
    /// line" while typing, not "delete the selected rows".
    var isEditingCell: Bool { editField != nil }

    /// Responder-chain entry point for ⌘C. Reached only when no text field is
    /// editing — the field editor handles copy: first while a cell is open for
    /// editing, which is what makes ⌘C/⌘X/⌘V work inside a cell.
    @objc func copy(_ sender: Any?) {
        copyCellValue(sender)
    }

    @objc func copyCellValue(_ sender: Any?) {
        guard let text = selectedCellText() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc func copyRowValues(_ sender: Any?) {
        guard let text = selectedRowText(withHeaders: false) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc func copyColumnValues(_ sender: Any?) {
        guard let text = selectedColumnText() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc func copyWithHeaders(_ sender: Any?) {
        guard let text = selectedRowText(withHeaders: true) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func filterForValue(_ sender: NSMenuItem) {
        guard let duckValue = sender.representedObject as? DuckDBValue else { return }
        addQuickFilter(for: duckValue, negate: false)
    }

    @objc private func excludeValue(_ sender: NSMenuItem) {
        guard let duckValue = sender.representedObject as? DuckDBValue else { return }
        addQuickFilter(for: duckValue, negate: true)
    }

    private func addQuickFilter(for value: DuckDBValue, negate: Bool) {
        let columnName = selectedColumnName
        guard !columnName.isEmpty else { return }

        let filterValue: FilterValue
        let filterOp: FilterOperator

        switch value {
        case .null:
            filterOp = .isNull
            filterValue = .none
        case .boolean(let b):
            filterOp = b ? .isTrue : .isFalse
            filterValue = .none
        case .integer(let n):
            filterOp = .equals
            filterValue = .number(Double(n))
        case .double(let n):
            filterOp = .equals
            filterValue = .number(n)
        case .string(let s):
            filterOp = .equals
            filterValue = .string(s)
        case .date(let s):
            filterOp = .equals
            filterValue = .string(s)
        }

        let filter = ColumnFilter(column: columnName, operator: filterOp, value: filterValue, negate: negate)
        addFilter(filter)
    }

    // MARK: - Column Management (Hide/Show/Auto-fit)

    func hideColumn(_ columnName: String) {
        hiddenColumns.insert(columnName)
        let identifier = NSUserInterfaceItemIdentifier(columnName)
        if let index = tableView.tableColumns.firstIndex(where: { $0.identifier == identifier }) {
            let col = tableView.tableColumns[index]
            // Clear sparkline data before removal (US-103)
            (col.headerCell as? SparklineHeaderCell)?.clearSummary()
            tableView.removeTableColumn(col)
        }
    }

    func showColumn(_ columnName: String) {
        hiddenColumns.remove(columnName)

        guard let descriptor = allColumnDescriptors.first(where: { $0.name == columnName }) else { return }

        let column = makeTableColumn(for: descriptor)

        // Insert at the original position (or at end if other columns are hidden)
        let originalIndex = allColumnDescriptors.firstIndex(of: descriptor) ?? allColumnDescriptors.count - 1
        var insertAt = tableView.numberOfColumns
        for (i, tableCol) in tableView.tableColumns.enumerated() {
            if let desc = allColumnDescriptors.first(where: { $0.name == tableCol.identifier.rawValue }),
               let descIndex = allColumnDescriptors.firstIndex(of: desc),
               descIndex > originalIndex {
                insertAt = i
                break
            }
        }

        tableView.addTableColumn(column)
        if insertAt < tableView.numberOfColumns - 1 {
            tableView.moveColumn(tableView.numberOfColumns - 1, toColumn: insertAt)
        }

        // Restore sort indicator if applicable
        updateSortIndicators()
        tableView.reloadData()
    }

    /// Auto-fits the column width to the content of visible rows.
    func autoFitColumn(at columnIndex: Int) {
        guard columnIndex >= 0, columnIndex < tableView.numberOfColumns else { return }
        guard let session = fileSession else { return }

        let tableColumn = tableView.tableColumns[columnIndex]
        let columnName = tableColumn.identifier.rawValue
        let descriptor = session.columns.first(where: { $0.name == columnName })
        let displayType = descriptor?.displayType ?? .text

        // Measure header width
        var maxWidth = (tableColumn.title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]).width + 16

        // Scan visible rows for max content width
        let visibleRange = tableView.rows(in: tableView.visibleRect)
        for row in visibleRange.location..<(visibleRange.location + visibleRange.length) {
            guard row >= 0, row < session.viewState.totalFilteredRows else { continue }
            if let value = session.rowCache.value(forRow: row, columnName: columnName) {
                let formatted = formatValue(value, displayType: displayType)
                let width = formatted.size().width
                maxWidth = max(maxWidth, width)
            }
        }

        // Add padding
        tableColumn.width = min(max(maxWidth + 16, tableColumn.minWidth), tableColumn.maxWidth)
    }

    /// Auto-fits all columns based on header text and sampled data, then
    /// distributes remaining space if columns are narrower than the view.
    func autoFitAllColumns() {
        guard let session = fileSession else { return }

        let headerFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let sampleCount = min(100, session.viewState.totalFilteredRows)

        for tableColumn in tableView.tableColumns {
            let columnName = tableColumn.identifier.rawValue
            let descriptor = session.columns.first(where: { $0.name == columnName })
            let displayType = descriptor?.displayType ?? .text

            // Measure header title
            var maxWidth = (tableColumn.title as NSString).size(
                withAttributes: [.font: headerFont]
            ).width + 16

            // Sample first N cached rows
            for row in 0..<sampleCount {
                if let value = session.rowCache.value(forRow: row, columnName: columnName) {
                    let formatted = formatValue(value, displayType: displayType)
                    let width = formatted.size().width
                    maxWidth = max(maxWidth, width)
                }
            }

            // Clamp: at least minWidth, at most 400 on initial auto-fit
            tableColumn.width = min(max(maxWidth + 16, tableColumn.minWidth), 400)
        }

        // If total column width < visible width, distribute extra space proportionally
        let intercell = tableView.intercellSpacing.width
        let totalColumnWidth = tableView.tableColumns.reduce(CGFloat(0)) { $0 + $1.width + intercell }
        let visibleWidth = scrollView.contentSize.width

        if totalColumnWidth < visibleWidth, !tableView.tableColumns.isEmpty {
            let extra = visibleWidth - totalColumnWidth
            let perColumn = extra / CGFloat(tableView.tableColumns.count)
            for tableColumn in tableView.tableColumns {
                tableColumn.width += perColumn
            }
        }
    }

    // MARK: - Private Helpers

    private func typeLabel(for displayType: DisplayType) -> String {
        switch displayType {
        case .text:     return "text"
        case .integer:  return "int"
        case .float:    return "float"
        case .date:     return "date"
        case .boolean:  return "bool"
        case .unknown:  return "?"
        }
    }

    /// Returns the SF Symbol name for a given display type.
    private func typeIconName(for displayType: DisplayType) -> String {
        switch displayType {
        case .text:     return "textformat"
        case .integer:  return "number"
        case .float:    return "textformat.123"
        case .date:     return "calendar"
        case .boolean:  return "checkmark.circle"
        case .unknown:  return "questionmark.circle"
        }
    }

    /// Returns the full DuckDB type name for tooltip display.
    private func duckDBTypeName(for descriptor: ColumnDescriptor) -> String {
        switch descriptor.duckDBType {
        case .varchar:    return "VARCHAR"
        case .integer:    return "INTEGER"
        case .bigint:     return "BIGINT"
        case .double:     return "DOUBLE"
        case .float:      return "FLOAT"
        case .boolean:    return "BOOLEAN"
        case .date:       return "DATE"
        case .timestamp:  return "TIMESTAMP"
        case .blob:       return "BLOB"
        case .unknown:    return "UNKNOWN"
        }
    }

    /// Builds an attributed string with a type icon followed by the column name.
    private func buildHeaderAttributedString(columnName: String, descriptor: ColumnDescriptor, sortSuffix: String = "") -> NSAttributedString {
        let result = NSMutableAttributedString()

        // Add SF Symbol icon
        let iconName = typeIconName(for: descriptor.displayType)
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 10, weight: .regular)
        if let image = NSImage(systemSymbolName: iconName, accessibilityDescription: typeLabel(for: descriptor.displayType)) {
            let configuredImage = image.withSymbolConfiguration(symbolConfig) ?? image
            let tintedImage = configuredImage.tinted(with: .secondaryLabelColor)
            let attachment = NSTextAttachment()
            attachment.image = tintedImage
            // Adjust vertical alignment: shift the icon down slightly to align with text baseline
            let iconSize = tintedImage.size
            attachment.bounds = CGRect(x: 0, y: -1, width: iconSize.width, height: iconSize.height)
            result.append(NSAttributedString(attachment: attachment))
        }

        // 4pt spacing between icon and column name
        result.append(NSAttributedString(string: "\u{2009} ")) // thin space + regular space ≈ 4pt

        // Column name (uppercased unless disabled in settings)
        result.append(NSAttributedString(string: headerTitle(for: columnName)))

        // Sort suffix (e.g., " ▲" or " 1▲")
        if !sortSuffix.isEmpty {
            result.append(NSAttributedString(string: " \(sortSuffix)"))
        }

        return result
    }

    private func makeTableColumn(for descriptor: ColumnDescriptor) -> NSTableColumn {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(descriptor.name))
        column.title = headerTitle(for: descriptor.name) // plain title for internal use
        column.width = widthForColumn(descriptor)
        column.minWidth = 50
        column.maxWidth = 2000

        // Set tooltip to full DuckDB type name
        column.headerToolTip = duckDBTypeName(for: descriptor)

        // Use SparklineHeaderCell for sparkline rendering in column headers
        let sparklineCell = SparklineHeaderCell()
        column.headerCell = sparklineCell

        // Apply column summary if available and sparklines are enabled
        if SettingsManager.shared.showSparklines,
           let session = fileSession,
           let summary = session.columnSummaries[descriptor.name] {
            sparklineCell.columnSummary = summary
        }

        styleHeaderCell(column.headerCell, descriptor: descriptor)

        return column
    }

    /// Applies bold font, type icon, and numeric right-alignment to a header cell via attributed string.
    /// When `isSelected` is true, the header cell gets a tinted background color.
    private func styleHeaderCell(_ headerCell: NSTableHeaderCell, descriptor: ColumnDescriptor, sortSuffix: String = "", isSelected: Bool = false) {
        let isNumeric = descriptor.displayType == .integer || descriptor.displayType == .float
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = isNumeric ? .right : .left
        paragraphStyle.lineBreakMode = .byTruncatingTail

        let attrStr = buildHeaderAttributedString(
            columnName: descriptor.name,
            descriptor: descriptor,
            sortSuffix: sortSuffix
        )

        // Apply bold font and paragraph style to the full string
        let styled = NSMutableAttributedString(attributedString: attrStr)
        styled.addAttributes([
            .font: NSFont.boldSystemFont(ofSize: NSFont.smallSystemFontSize),
            .paragraphStyle: paragraphStyle,
        ], range: NSRange(location: 0, length: styled.length))

        // Apply selection tint via background color on the attributed string
        if isSelected {
            styled.addAttribute(
                .backgroundColor,
                value: NSColor.controlAccentColor.withAlphaComponent(0.15),
                range: NSRange(location: 0, length: styled.length)
            )
        }

        headerCell.attributedStringValue = styled
    }

    /// Styles a computed column header cell with formula indicator, sort suffix, and selection state.
    private func styleComputedHeaderCell(_ headerCell: NSTableHeaderCell, name: String, sortSuffix: String = "", isSelected: Bool = false) {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .left
        paragraphStyle.lineBreakMode = .byTruncatingTail

        let result = NSMutableAttributedString()

        // Formula indicator
        result.append(NSAttributedString(string: "\u{0192} ", attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold),
            .foregroundColor: NSColor.systemPurple,
        ]))

        // Column name (italic)
        result.append(NSAttributedString(string: headerTitle(for: name)))

        // Sort suffix
        if !sortSuffix.isEmpty {
            result.append(NSAttributedString(string: " \(sortSuffix)"))
        }

        // Apply italic font to the whole string
        result.addAttributes([
            .font: NSFontManager.shared.convert(NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), toHaveTrait: .italicFontMask),
            .paragraphStyle: paragraphStyle,
        ], range: NSRange(location: 0, length: result.length))

        // Re-apply formula indicator style
        result.addAttributes([
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold),
            .foregroundColor: NSColor.systemPurple,
        ], range: NSRange(location: 0, length: 2))

        // Apply selection tint
        if isSelected {
            result.addAttribute(
                .backgroundColor,
                value: NSColor.controlAccentColor.withAlphaComponent(0.15),
                range: NSRange(location: 0, length: result.length)
            )
        }

        headerCell.attributedStringValue = result
    }

    private func widthForColumn(_ descriptor: ColumnDescriptor) -> CGFloat {
        let headerWidth = (descriptor.name as NSString).size(
            withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]
        ).width + 40 // padding for type label and header chrome
        return max(headerWidth, 100)
    }

    private static let rightParagraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.alignment = .right
        return style
    }()

    private func formatValue(
        _ value: DuckDBValue,
        displayType: DisplayType,
        rightAlign: Bool = false,
        linkURL: URL? = nil,
        isRowSelected: Bool = false
    ) -> NSAttributedString {
        // Explicit cell font so rendering and auto-fit width measurement agree.
        var attrs: [NSAttributedString.Key: Any] = [.font: currentCellFont]
        if rightAlign {
            attrs[.paragraphStyle] = TableViewController.rightParagraphStyle
        }

        switch value {
        case .null:
            attrs[.font] = NSFont.systemFont(ofSize: NSFont.systemFontSize).italic
            attrs[.foregroundColor] = NSColor.tertiaryLabelColor
            return NSAttributedString(string: "NULL", attributes: attrs)
        case .integer(let v):
            let text = integerFormatter.string(from: NSNumber(value: v)) ?? String(v)
            return NSAttributedString(string: text, attributes: attrs)
        case .double(let v):
            let text = floatFormatter.string(from: NSNumber(value: v)) ?? String(v)
            return NSAttributedString(string: text, attributes: attrs)
        case .boolean(let v):
            return NSAttributedString(string: v ? "true" : "false", attributes: attrs)
        case .date(let v):
            // Re-format date according to user settings
            if let parsed = TableViewController.isoDateParser.date(from: v) {
                return NSAttributedString(string: dateFormatter.string(from: parsed), attributes: attrs)
            }
            return NSAttributedString(string: v, attributes: attrs)
        case .string(let v):
            if linkURL != nil {
                attrs[.foregroundColor] = GridCellTextField.linkTextColor(isSelected: isRowSelected)
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            return NSAttributedString(string: v, attributes: attrs)
        }
    }

    /// Identifier for the edited-cell dot layer.
    private static let editedDotLayerName = "editedCellDot"

    /// Adds or removes a small colored dot in the top-right corner of a cell
    /// to indicate that the cell has been edited since the last save.
    private func updateEditedDot(on cell: NSTextField, row: Int, columnName: String, session: FileSession) {
        let existingDot = cell.layer?.sublayers?.first(where: { $0.name == TableViewController.editedDotLayerName })

        // Check if this cell is edited by looking up the rowid
        var isEdited = false
        if !session.editedCells.isEmpty,
           let rowidValue = session.rowCache.value(forRow: row, columnName: "_gridka_rowid"),
           case .integer(let rowid) = rowidValue {
            isEdited = session.editedCells.contains(EditedCell(rowid: rowid, column: columnName))
        }

        if isEdited {
            let dotSize: CGFloat = 3
            if let dot = existingDot {
                // Reposition the existing dot (in case cell was resized)
                dot.frame = CGRect(
                    x: cell.bounds.width - dotSize - 2,
                    y: 2,
                    width: dotSize,
                    height: dotSize
                )
            } else {
                let dot = CALayer()
                dot.name = TableViewController.editedDotLayerName
                dot.backgroundColor = NSColor.controlAccentColor.cgColor
                dot.cornerRadius = 1.5
                // Position in top-right corner. In a flipped coordinate system
                // (NSTableView cells), y=0 is top, so use y=2 for top-right.
                dot.frame = CGRect(
                    x: cell.bounds.width - dotSize - 2,
                    y: 2,
                    width: dotSize,
                    height: dotSize
                )
                // Auto-resize to stay in top-right when cell width changes
                dot.autoresizingMask = [.layerMinXMargin]
                cell.layer?.addSublayer(dot)
            }
        } else {
            existingDot?.removeFromSuperlayer()
        }
    }

    private func requestPageFetch(forRow row: Int) {
        guard let session = fileSession else { return }
        let pageIndex = session.rowCache.pageIndex(forRow: row)

        guard !fetchingPages.contains(pageIndex) else { return }
        fetchingPages.insert(pageIndex)

        session.fetchPage(index: pageIndex) { [weak self] result in
            guard let self = self else { return }
            self.fetchingPages.remove(pageIndex)

            switch result {
            case .success(let page):
                let currentRowCount = self.tableView.numberOfRows
                let startRow = page.startRow
                let clampedEnd = min(startRow + page.data.count, currentRowCount)

                // Skip reload entirely if page is outside current row bounds
                // (stale fetch from before a filter/search reduced the row count)
                guard startRow < currentRowCount, startRow < clampedEnd else { break }

                let rowRange = IndexSet(integersIn: startRow..<clampedEnd)
                let colRange = IndexSet(integersIn: 0..<self.tableView.numberOfColumns)
                self.tableView.reloadData(forRowIndexes: rowRange, columnIndexes: colRange)
            case .failure:
                break
            }
        }
    }
}

// MARK: - NSMenuItemValidation

extension TableViewController: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(copy(_:)) {
            return selectedCellText() != nil
        }
        return true
    }
}

// MARK: - NSTextFieldDelegate (Inline Cell Editing)

extension TableViewController: NSTextFieldDelegate {

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            // Enter — commit the edit
            commitEdit()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            // Escape — cancel the edit
            cancelEdit()
            view.window?.makeFirstResponder(tableView)
            return true
        }
        if commandSelector == #selector(NSResponder.insertTab(_:)) {
            // Tab — commit and move to next cell
            commitEditAndMove(direction: .forward)
            return true
        }
        if commandSelector == #selector(NSResponder.insertBacktab(_:)) {
            // Shift+Tab — commit and move to previous cell
            commitEditAndMove(direction: .backward)
            return true
        }
        return false
    }
}

// MARK: - NSTableViewDataSource

extension TableViewController: NSTableViewDataSource {
    func numberOfRows(in tableView: NSTableView) -> Int {
        return fileSession?.viewState.totalFilteredRows ?? 0
    }
}

// MARK: - NSTableViewDelegate

extension TableViewController: NSTableViewDelegate {

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        if let rowView = tableView.makeView(
            withIdentifier: GridTableRowView.reuseIdentifier,
            owner: self
        ) as? GridTableRowView {
            return rowView
        }

        let rowView = GridTableRowView()
        rowView.identifier = GridTableRowView.reuseIdentifier
        return rowView
    }

    func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
        guard let session = fileSession else { return }
        let columnName = tableColumn.identifier.rawValue

        // Skip if file isn't fully loaded yet
        guard session.isFullyLoaded else { return }

        let modifiers = NSEvent.modifierFlags
        let isOptionHeld = modifiers.contains(.option)
        let isShiftHeld = modifiers.contains(.shift)

        if isOptionHeld {
            // Option+click (or Shift+Option+click): sort by this column
            var sortColumns = session.viewState.sortColumns

            if let existingIndex = sortColumns.firstIndex(where: { $0.column == columnName }) {
                let current = sortColumns[existingIndex]
                switch current.direction {
                case .ascending:
                    sortColumns[existingIndex] = SortColumn(column: columnName, direction: .descending)
                case .descending:
                    sortColumns.remove(at: existingIndex)
                }
            } else {
                if isShiftHeld {
                    sortColumns.append(SortColumn(column: columnName, direction: .ascending))
                } else {
                    sortColumns = [SortColumn(column: columnName, direction: .ascending)]
                }
            }

            onSortChanged?(sortColumns)
        } else {
            // Plain click: select this column (toggle off if already selected)
            let newSelection = (session.viewState.selectedColumn == columnName) ? nil : columnName
            onColumnSelected?(newSelection)
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let tableColumn = tableColumn, let session = fileSession else { return nil }

        let identifier = tableColumn.identifier
        let columnName = identifier.rawValue

        var cellView = tableView.makeView(withIdentifier: identifier, owner: self) as? GridCellTextField
        if cellView == nil {
            let textField = GridCellTextField()
            textField.identifier = identifier
            textField.isBordered = false
            textField.drawsBackground = false
            textField.isEditable = false
            textField.isSelectable = false
            textField.lineBreakMode = .byTruncatingTail
            textField.cell?.truncatesLastVisibleLine = true
            textField.wantsLayer = true
            cellView = textField
        }

        guard let cell = cellView else { return nil }
        // Set on every pass so reused cells pick up font setting changes.
        cell.font = currentCellFont

        let value = session.rowCache.value(forRow: row, columnName: columnName)

        let descriptor = session.columns.first(where: { $0.name == columnName })
        let displayType = descriptor?.displayType ?? .text
        let isNumeric = displayType == .integer || displayType == .float

        if let value = value {
            let linkURL: URL?
            if SettingsManager.shared.clickableWebLinks,
               case .string(let text) = value {
                linkURL = HTTPURLParser.parse(
                    text,
                    allowUserInfo: SettingsManager.shared.allowCredentialedWebLinks
                )
            } else {
                linkURL = nil
            }
            cell.attributedStringValue = formatValue(
                value,
                displayType: displayType,
                rightAlign: isNumeric,
                linkURL: linkURL,
                isRowSelected: tableView.selectedRowIndexes.contains(row)
            )
            cell.linkURL = linkURL
        } else {
            // Cache miss — show placeholder and request fetch
            cell.attributedStringValue = NSAttributedString(
                string: "...",
                attributes: [.foregroundColor: NSColor.tertiaryLabelColor]
            )
            cell.linkURL = nil
            requestPageFetch(forRow: row)
        }

        // Show/hide the edited cell dot indicator
        updateEditedDot(on: cell, row: row, columnName: columnName, session: session)

        return cell
    }
}

final class GridTableRowView: NSTableRowView {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("GridTableRowView")

    override var isSelected: Bool {
        didSet {
            guard isSelected != oldValue else { return }
            updateLinkTextColors()
        }
    }

    override var isEmphasized: Bool {
        didSet {
            guard isEmphasized != oldValue else { return }
            updateLinkTextColors()
        }
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        if let cell = subview as? GridCellTextField {
            cell.updateLinkTextColor(isSelected: isSelected, isEmphasized: isEmphasized)
        }
    }

    private func updateLinkTextColors() {
        for case let cell as GridCellTextField in subviews {
            cell.updateLinkTextColor(isSelected: isSelected, isEmphasized: isEmphasized)
        }
    }
}

final class GridCellTextField: NSTextField {
    private static let linkActivationModifiers: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

    static func shouldOpenLink(clickCount: Int, modifierFlags: NSEvent.ModifierFlags) -> Bool {
        return clickCount == 1 && modifierFlags.intersection(linkActivationModifiers).isEmpty
    }

    static func shouldSuppressEditingForLink(clickCount: Int, modifierFlags: NSEvent.ModifierFlags) -> Bool {
        return clickCount == 2 && modifierFlags.intersection(linkActivationModifiers).isEmpty
    }

    static func linkTextColor(isSelected: Bool, isEmphasized: Bool = true) -> NSColor {
        guard isSelected else { return .linkColor }
        return isEmphasized ? .alternateSelectedControlTextColor : .unemphasizedSelectedTextColor
    }

    var linkURL: URL? {
        didSet {
            if linkURL != oldValue {
                window?.invalidateCursorRects(for: self)
            }
        }
    }

    func updateLinkTextColor(isSelected: Bool, isEmphasized: Bool = true) {
        guard linkURL != nil, attributedStringValue.length > 0 else { return }

        let value = NSMutableAttributedString(attributedString: attributedStringValue)
        value.addAttribute(
            .foregroundColor,
            value: Self.linkTextColor(isSelected: isSelected, isEmphasized: isEmphasized),
            range: NSRange(location: 0, length: value.length)
        )
        attributedStringValue = value
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard linkURL != nil else { return }

        let cursorRect = linkTextRect.intersection(visibleRect)
        if !cursorRect.isEmpty {
            addCursorRect(cursorRect, cursor: .pointingHand)
        }
    }

    func isLink(at point: NSPoint) -> Bool {
        return linkURL != nil && linkTextRect.contains(point)
    }

    private var linkTextRect: NSRect {
        guard let cell else { return .zero }

        var textRect = cell.drawingRect(forBounds: bounds)
        textRect.size.width = min(ceil(attributedStringValue.size().width), textRect.width)
        return textRect
    }
}

// MARK: - NSMenuDelegate (Column Header + Cell Context Menu)

extension TableViewController: NSMenuDelegate {

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        // Cell context menu
        if menu.identifier == NSUserInterfaceItemIdentifier("cellContextMenu") {
            buildCellContextMenu(menu)
            return
        }

        // Column header context menu
        guard let session = fileSession, session.isFullyLoaded else { return }
        guard let headerView = tableView.headerView,
              let window = headerView.window else { return }

        // Convert mouse screen coordinates to header view local coordinates
        let screenPoint = NSEvent.mouseLocation
        let windowPoint = window.convertPoint(fromScreen: screenPoint)
        let localPoint = headerView.convert(windowPoint, from: nil)
        let clickedColumnIndex = headerView.column(at: localPoint)
        guard clickedColumnIndex >= 0, clickedColumnIndex < tableView.tableColumns.count else { return }

        let tableColumn = tableView.tableColumns[clickedColumnIndex]
        let columnName = tableColumn.identifier.rawValue
        let isComputed = computedColumnNames.contains(columnName)
        guard isComputed || session.columns.contains(where: { $0.name == columnName }) else { return }

        // Computed columns get a simplified context menu
        if isComputed {
            // Filter option for computed columns
            let filterItem = NSMenuItem(title: "Filter \"\(columnName)\"…", action: #selector(filterColumnClicked(_:)), keyEquivalent: "")
            filterItem.target = self
            filterItem.representedObject = columnName as NSString
            menu.addItem(filterItem)

            menu.addItem(NSMenuItem.separator())

            // Remove Computed Column option
            let removeItem = NSMenuItem(title: "Remove Computed Column", action: #selector(removeComputedColumnClicked(_:)), keyEquivalent: "")
            removeItem.target = self
            removeItem.representedObject = columnName as NSString
            menu.addItem(removeItem)
            return
        }

        // Filter option
        let filterItem = NSMenuItem(title: "Filter \"\(columnName)\"…", action: #selector(filterColumnClicked(_:)), keyEquivalent: "")
        filterItem.target = self
        filterItem.representedObject = columnName as NSString
        menu.addItem(filterItem)

        // Rename Column option (hidden for _gridka_rowid)
        if columnName != "_gridka_rowid" {
            let renameItem = NSMenuItem(title: "Rename Column…", action: #selector(renameColumnClicked(_:)), keyEquivalent: "")
            renameItem.target = self
            renameItem.representedObject = columnName as NSString
            menu.addItem(renameItem)
        }

        // Change Type submenu (hidden for _gridka_rowid)
        if columnName != "_gridka_rowid",
           let descriptor = session.columns.first(where: { $0.name == columnName }) {
            let changeTypeItem = NSMenuItem(title: "Change Type", action: nil, keyEquivalent: "")
            let typeSubmenu = NSMenu()

            let typeOptions: [(String, String, DisplayType)] = [
                ("Text", "VARCHAR", .text),
                ("Integer", "BIGINT", .integer),
                ("Float", "DOUBLE", .float),
                ("Date", "DATE", .date),
                ("Boolean", "BOOLEAN", .boolean),
            ]

            for (title, duckDBType, displayType) in typeOptions {
                let item = NSMenuItem(title: title, action: #selector(changeColumnTypeClicked(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = [columnName, duckDBType] as [String]
                // Show checkmark for the current type
                if descriptor.displayType == displayType {
                    item.state = .on
                }
                typeSubmenu.addItem(item)
            }

            changeTypeItem.submenu = typeSubmenu
            menu.addItem(changeTypeItem)
        }

        // Delete Column option (hidden for _gridka_rowid)
        if columnName != "_gridka_rowid" {
            let deleteItem = NSMenuItem(title: "Delete Column", action: #selector(deleteColumnClicked(_:)), keyEquivalent: "")
            deleteItem.target = self
            deleteItem.representedObject = columnName as NSString
            menu.addItem(deleteItem)
        }

        menu.addItem(NSMenuItem.separator())

        // Value Frequency option
        let frequencyItem = NSMenuItem(title: "Value Frequency…", action: #selector(valueFrequencyClicked(_:)), keyEquivalent: "")
        frequencyItem.target = self
        frequencyItem.representedObject = columnName as NSString
        menu.addItem(frequencyItem)

        menu.addItem(NSMenuItem.separator())

        // Hide Column option (only if more than 1 column visible)
        if tableView.tableColumns.count > 1 {
            let hideItem = NSMenuItem(title: "Hide Column", action: #selector(hideColumnClicked(_:)), keyEquivalent: "")
            hideItem.target = self
            hideItem.representedObject = columnName as NSString
            menu.addItem(hideItem)
        }

        // Show Columns submenu (only if there are hidden columns)
        if !hiddenColumns.isEmpty {
            let showItem = NSMenuItem(title: "Show Columns", action: nil, keyEquivalent: "")
            let showSubmenu = NSMenu()

            for descriptor in allColumnDescriptors where hiddenColumns.contains(descriptor.name) {
                let item = NSMenuItem(
                    title: "\(descriptor.name) (\(typeLabel(for: descriptor.displayType)))",
                    action: #selector(showColumnClicked(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = descriptor.name as NSString
                showSubmenu.addItem(item)
            }

            showItem.submenu = showSubmenu
            menu.addItem(showItem)
        }
    }

    private func buildCellContextMenu(_ menu: NSMenu) {
        let clickedRow = tableView.clickedRow
        let clickedCol = tableView.clickedColumn
        guard clickedRow >= 0, clickedCol >= 0, clickedCol < tableView.numberOfColumns else { return }

        // Update selection to the right-clicked cell
        selectedRow = clickedRow
        selectedColumnName = tableView.tableColumns[clickedCol].identifier.rawValue
        tableView.selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
        updateCellHighlight(row: clickedRow, column: clickedCol)
        updateDetailPane()
        statusBar.updateCellLocation(row: clickedRow, columnName: selectedColumnName)

        let copyCell = NSMenuItem(title: "Copy Cell", action: #selector(copyCellValue(_:)), keyEquivalent: "")
        copyCell.target = self
        menu.addItem(copyCell)

        let copyRow = NSMenuItem(title: "Copy Row", action: #selector(copyRowValues(_:)), keyEquivalent: "")
        copyRow.target = self
        menu.addItem(copyRow)

        let copyHeaders = NSMenuItem(title: "Copy with Headers", action: #selector(copyWithHeaders(_:)), keyEquivalent: "")
        copyHeaders.target = self
        menu.addItem(copyHeaders)

        // Filter by value actions (only if we can read the cell value)
        if let session = fileSession,
           let value = session.rowCache.value(forRow: clickedRow, columnName: selectedColumnName) {

            menu.addItem(NSMenuItem.separator())

            let filterFor = NSMenuItem(title: "Filter for This Value", action: #selector(filterForValue(_:)), keyEquivalent: "")
            filterFor.target = self
            filterFor.representedObject = value
            menu.addItem(filterFor)

            let filterExclude = NSMenuItem(title: "Exclude This Value", action: #selector(excludeValue(_:)), keyEquivalent: "")
            filterExclude.target = self
            filterExclude.representedObject = value
            menu.addItem(filterExclude)
        }
    }

    @objc private func filterColumnClicked(_ sender: NSMenuItem) {
        guard let columnName = sender.representedObject as? String,
              let session = fileSession else { return }

        // Look up descriptor from base columns, or create a synthetic one for computed columns
        let descriptor: ColumnDescriptor
        if let baseDescriptor = session.columns.first(where: { $0.name == columnName }) {
            descriptor = baseDescriptor
        } else if computedColumnNames.contains(columnName) {
            // Computed columns use text display type — provides the broadest filter operators
            descriptor = ColumnDescriptor(name: columnName, duckDBType: .varchar, displayType: .text, index: -1)
        } else {
            return
        }

        guard let headerView = tableView.headerView else { return }
        let columnIndex = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier(columnName))
        guard columnIndex >= 0 else { return }

        let headerRect = headerView.headerRect(ofColumn: columnIndex)
        showFilterPopover(for: descriptor, relativeTo: headerRect, of: headerView)
    }

    @objc private func renameColumnClicked(_ sender: NSMenuItem) {
        guard let columnName = sender.representedObject as? String,
              let session = fileSession else { return }

        guard let headerView = tableView.headerView else { return }
        let columnIndex = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier(columnName))
        guard columnIndex >= 0 else { return }

        let existingNames = session.columns.map { $0.name }
        let headerRect = headerView.headerRect(ofColumn: columnIndex)

        let renameVC = RenameColumnPopoverController(
            currentName: columnName,
            existingNames: existingNames
        )
        renameVC.onRename = { [weak self] newName in
            self?.onColumnRenamed?(columnName, newName)
        }

        let popover = NSPopover()
        popover.contentViewController = renameVC
        popover.behavior = .transient
        renameVC.popover = popover
        popover.show(relativeTo: headerRect, of: headerView, preferredEdge: .maxY)
        activePopover = popover
    }

    @objc private func changeColumnTypeClicked(_ sender: NSMenuItem) {
        guard let params = sender.representedObject as? [String],
              params.count == 2 else { return }
        let columnName = params[0]
        let duckDBType = params[1]

        // If the current type already matches, do nothing
        guard let session = fileSession,
              let descriptor = session.columns.first(where: { $0.name == columnName }) else { return }

        let currentDuckDBType: String
        switch descriptor.displayType {
        case .text:     currentDuckDBType = "VARCHAR"
        case .integer:  currentDuckDBType = "BIGINT"
        case .float:    currentDuckDBType = "DOUBLE"
        case .date:     currentDuckDBType = "DATE"
        case .boolean:  currentDuckDBType = "BOOLEAN"
        case .unknown:  currentDuckDBType = ""
        }
        guard duckDBType != currentDuckDBType else { return }

        onColumnTypeChanged?(columnName, duckDBType)
    }

    @objc private func deleteColumnClicked(_ sender: NSMenuItem) {
        guard let columnName = sender.representedObject as? String else { return }
        guard let window = view.window else { return }

        let alert = NSAlert()
        alert.messageText = "Delete column \"\(columnName)\"?"
        alert.informativeText = "This cannot be undone."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")

        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.onColumnDeleted?(columnName)
        }
    }

    @objc private func removeComputedColumnClicked(_ sender: NSMenuItem) {
        guard let columnName = sender.representedObject as? String else { return }
        onComputedColumnRemoved?(columnName)
    }

    @objc private func valueFrequencyClicked(_ sender: NSMenuItem) {
        guard let columnName = sender.representedObject as? String else { return }
        onValueFrequency?(columnName)
    }

    @objc private func hideColumnClicked(_ sender: NSMenuItem) {
        guard let columnName = sender.representedObject as? String else { return }
        hideColumn(columnName)
    }

    @objc private func showColumnClicked(_ sender: NSMenuItem) {
        guard let columnName = sender.representedObject as? String else { return }
        showColumn(columnName)
    }
}

// MARK: - NSSplitViewDelegate

extension TableViewController: NSSplitViewDelegate {

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofDividerAt dividerIndex: Int) -> CGFloat {
        if splitView === outerSplitView {
            // Main content area needs at least 300pt
            return 300
        }
        // Inner split: table needs at least 100pt
        return 100
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofDividerAt dividerIndex: Int) -> CGFloat {
        if splitView === outerSplitView {
            // Profiler sidebar needs at least 240pt
            return splitView.bounds.width - 240
        }
        // Inner split: detail pane needs at least 60pt
        return splitView.bounds.height - 60
    }

    func splitView(_ splitView: NSSplitView, shouldAdjustSizeOfSubview view: NSView) -> Bool {
        if splitView === outerSplitView {
            // Main content absorbs size changes; profiler sidebar keeps its width.
            return view !== profilerSidebar
        }
        // Inner split: table absorbs size changes; detail pane keeps its height.
        return view !== detailPane
    }
}

// MARK: - AutoFitTableHeaderView

/// Custom NSTableHeaderView subclass that detects double-clicks on column border
/// dividers to trigger auto-fit column width, and routes clicks on the sort indicator
/// area to sort instead of column select.
private final class AutoFitTableHeaderView: NSTableHeaderView {

    weak var tableViewController: TableViewController?

    /// Width of the clickable sort indicator area on the right side of each header cell.
    private static let sortIndicatorClickWidth: CGFloat = 24

    init(tableViewController: TableViewController) {
        self.tableViewController = tableViewController
        super.init(frame: NSRect(x: 0, y: 0, width: 0, height: SparklineHeaderCell.totalHeaderHeight))
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func mouseDown(with event: NSEvent) {
        let localPoint = convert(event.locationInWindow, from: nil)

        if event.clickCount == 2 {
            if let columnIndex = columnBorderIndex(at: localPoint) {
                tableViewController?.autoFitColumn(at: columnIndex)
                return
            }
        }

        // Check if click is in the sparkline area (lower ~16pt) of a column header.
        // This selects the column AND opens the profiler.
        if event.clickCount == 1, !event.modifierFlags.contains(.option) {
            if let columnIndex = sparklineColumnIndex(at: localPoint) {
                tableViewController?.handleSparklineClick(columnIndex: columnIndex)
                return
            }
        }

        // Check if click is in the sort indicator area of a sorted column
        if event.clickCount == 1, !event.modifierFlags.contains(.option) {
            if let columnIndex = sortIndicatorColumnIndex(at: localPoint) {
                tableViewController?.handleSortIndicatorClick(columnIndex: columnIndex, event: event)
                return
            }
        }

        super.mouseDown(with: event)
    }

    /// Returns the index of the column whose right-edge border is near the given point,
    /// or nil if the point is not near a column border.
    private func columnBorderIndex(at point: NSPoint) -> Int? {
        guard let tableView = tableView else { return nil }
        let borderThreshold: CGFloat = 4.0

        var xOffset: CGFloat = 0
        for (index, column) in tableView.tableColumns.enumerated() {
            xOffset += column.width + tableView.intercellSpacing.width
            if abs(point.x - xOffset) <= borderThreshold {
                return index
            }
        }
        return nil
    }

    /// Returns the column index if the click point is within the sparkline area
    /// (lower ~16pt) of any column header. Returns nil if the click is in the text area above.
    private func sparklineColumnIndex(at point: NSPoint) -> Int? {
        guard let tableView = tableView else { return nil }
        let sparklineTop = SparklineHeaderCell.totalHeaderHeight - SparklineHeaderCell.sparklineHeight
        guard point.y >= sparklineTop else { return nil }

        var xOffset: CGFloat = 0
        for (index, column) in tableView.tableColumns.enumerated() {
            let columnRight = xOffset + column.width
            if point.x >= xOffset && point.x <= columnRight {
                return index
            }
            xOffset = columnRight + tableView.intercellSpacing.width
        }
        return nil
    }

    /// Returns the column index if the click point is within the sort indicator area
    /// (rightmost ~24pt) of a currently-sorted column. Returns nil otherwise.
    private func sortIndicatorColumnIndex(at point: NSPoint) -> Int? {
        guard let tableView = tableView,
              let session = tableViewController?.fileSession else { return nil }
        let sortColumns = session.viewState.sortColumns
        guard !sortColumns.isEmpty else { return nil }

        var xOffset: CGFloat = 0
        for (index, column) in tableView.tableColumns.enumerated() {
            let columnRight = xOffset + column.width
            let indicatorLeft = columnRight - Self.sortIndicatorClickWidth

            if point.x >= indicatorLeft && point.x <= columnRight {
                let columnName = column.identifier.rawValue
                if sortColumns.contains(where: { $0.column == columnName }) {
                    return index
                }
            }
            xOffset = columnRight + tableView.intercellSpacing.width
        }
        return nil
    }
}

// MARK: - GridkaContainerView (frame-based layout)

/// A plain NSView that lays out filterBar, searchBar, splitView, and statusBar
/// using frame math — no Auto Layout constraints. This prevents the window from
/// deriving its size from the content's Auto Layout fitting size.
final class GridkaContainerView: NSView {
    var filterBar: NSView!
    var searchBar: NSView!
    var analysisBar: NSView!
    var splitView: NSView!
    var statusBar: NSView!

    override var isFlipped: Bool { true }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        layoutChildren()
    }

    func layoutChildren() {
        guard let filterBar, let searchBar, let splitView, let statusBar else { return }
        let w = bounds.width
        let h = bounds.height
        let statusH: CGFloat = 22
        let filterH: CGFloat = filterBar.isHidden ? 0 : (filterBar as? FilterBarView)?.currentHeight ?? 0
        let searchH: CGFloat = searchBar.isHidden ? 0 : (searchBar as? SearchBarView)?.currentHeight ?? 0
        let analysisH: CGFloat = analysisBar?.isHidden ?? true ? 0 : (analysisBar as? AnalysisToolbarView)?.currentHeight ?? 0

        var y: CGFloat = 0
        analysisBar?.frame = NSRect(x: 0, y: y, width: w, height: analysisH)
        y += analysisH
        filterBar.frame = NSRect(x: 0, y: y, width: w, height: filterH)
        y += filterH
        searchBar.frame = NSRect(x: 0, y: y, width: w, height: searchH)
        y += searchH
        statusBar.frame = NSRect(x: 0, y: h - statusH, width: w, height: statusH)

        // Only update splitView.frame when it actually changed.
        // Setting the frame triggers NSSplitView.resizeSubviews() internally,
        // which can redistribute subviews and undo divider positioning.
        let newSplitFrame = NSRect(x: 0, y: y, width: w, height: max(0, h - y - statusH))
        if splitView.frame != newSplitFrame {
            splitView.frame = newSplitFrame
        }
    }
}

// MARK: - NSFont Italic Helper

private extension NSFont {
    var italic: NSFont {
        let descriptor = fontDescriptor.withSymbolicTraits(.italic)
        return NSFont(descriptor: descriptor, size: pointSize) ?? self
    }
}

// MARK: - NSImage Tinting Helper

private extension NSImage {
    /// Returns a copy of the image tinted with the specified color.
    func tinted(with color: NSColor) -> NSImage {
        guard let tinted = self.copy() as? NSImage else { return self }
        tinted.lockFocus()
        color.set()
        let imageRect = NSRect(origin: .zero, size: tinted.size)
        imageRect.fill(using: .sourceAtop)
        tinted.unlockFocus()
        tinted.isTemplate = false
        return tinted
    }
}


// MARK: - GutterScrollView

/// NSScrollView subclass that reserves space on the left for a row-number gutter.
/// Overrides `tile()` so that both the header clip view and content clip view
/// are offset by `gutterWidth`, preventing the gutter from overlapping column
/// headers or table content regardless of toolbar/layout changes.
final class GutterScrollView: NSScrollView {
    var gutterWidth: CGFloat = 0 {
        didSet { tile() }
    }

    override func tile() {
        super.tile()
        guard gutterWidth > 0 else { return }

        // Offset the content clip view (holds the table rows)
        var clipFrame = contentView.frame
        clipFrame.origin.x = gutterWidth
        clipFrame.size.width = bounds.width - gutterWidth
        contentView.frame = clipFrame

        // Offset the header clip view (holds the NSTableHeaderView).
        // Identify it by checking for an NSTableHeaderView child.
        for subview in subviews where subview !== contentView {
            guard let clipView = subview as? NSClipView,
                  clipView.documentView is NSTableHeaderView else { continue }
            var headerFrame = clipView.frame
            headerFrame.origin.x = gutterWidth
            headerFrame.size.width = bounds.width - gutterWidth
            clipView.frame = headerFrame
            break
        }
    }
}

// MARK: - RowNumberView

/// Custom view that draws row numbers in the frozen left gutter.
/// Added as a direct subview of NSScrollView, positioned over the left content inset.
/// Uses coordinate conversion from the tableView to position row numbers correctly.
final class RowNumberView: NSView {

    weak var tableView: NSTableView?
    var onRowClicked: ((Int) -> Void)?

    private var visibleRowRange: Range<Int> = 0..<0
    private let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
    private let textColor = NSColor.secondaryLabelColor
    private let bgColor = NSColor.windowBackgroundColor
    private let borderColor = NSColor.separatorColor

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
    }

    func updateVisibleRows() {
        guard let tableView = tableView else { return }
        let visibleRect = tableView.visibleRect
        let range = tableView.rows(in: visibleRect)
        guard range.length > 0 else { return }
        let start = max(0, range.location)
        let end = start + range.length
        visibleRowRange = start..<end
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let tableView = tableView else { return }

        // Background
        bgColor.setFill()
        bounds.fill()

        // Right border
        borderColor.setStroke()
        let borderPath = NSBezierPath()
        borderPath.move(to: NSPoint(x: bounds.maxX - 0.5, y: bounds.minY))
        borderPath.line(to: NSPoint(x: bounds.maxX - 0.5, y: bounds.maxY))
        borderPath.lineWidth = 1
        borderPath.stroke()

        // Draw row numbers using coordinate conversion
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .right
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: paragraphStyle,
        ]

        for row in visibleRowRange {
            let rowRect = tableView.rect(ofRow: row)
            let convertedRect = convert(rowRect, from: tableView)
            let drawRect = NSRect(
                x: 4,
                y: convertedRect.origin.y + 1,
                width: bounds.width - 10,
                height: convertedRect.height
            )
            guard drawRect.intersects(dirtyRect) else { continue }

            let text = "\(row + 1)"
            text.draw(in: drawRect, withAttributes: attrs)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let localPoint = convert(event.locationInWindow, from: nil)
        guard let tableView = tableView else { return }

        for row in visibleRowRange {
            let rowRect = tableView.rect(ofRow: row)
            let convertedRect = convert(rowRect, from: tableView)
            if localPoint.y >= convertedRect.origin.y && localPoint.y < convertedRect.maxY {
                onRowClicked?(row)
                return
            }
        }
    }
}

// MARK: - Previewer

#if false
#Preview {
    TableViewController()
}
#endif

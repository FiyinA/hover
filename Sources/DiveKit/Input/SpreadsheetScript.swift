/// The one script Hover runs in Numbers and Excel. It never changes: what to do comes in as JSON on standard input, so
/// nothing Holo or a sheet says is ever run as code.
enum SpreadsheetScript {
    static let source = #"""
        ObjC.import('Foundation');
        function run() {
            const data = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
            const q = JSON.parse($.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding).js);
            try {
                if (q.do === 'create') return JSON.stringify(create(q));
                const book = q.app === 'com.microsoft.Excel' ? excel(q) : numbers(q);
                if (q.at && ['id', 'sheet', 'table'].some(k => q.at[k] !== book.at[k])) throw new Error('changed');
                return JSON.stringify(Object.assign({ at: book.at, rows: book.rows, columns: book.columns }, book[q.do]()));
            } catch (e) {
                return JSON.stringify({ error: String(e.message || e), code: e.errorNumber || 0 });
            }
        }
        const two = n => String(n).padStart(2, '0');
        function plain(v) {
            if (v === undefined || v === null) return null;
            if (v instanceof Date) {
                const day = v.getFullYear() + '-' + two(v.getMonth() + 1) + '-' + two(v.getDate());
                return v.getHours() || v.getMinutes() ? day + ' ' + two(v.getHours()) + ':' + two(v.getMinutes()) : day;
            }
            return typeof v === 'object' ? String(v) : v;
        }
        function letters(n) { let s = ''; for (; n > 0; n = Math.floor((n - 1) / 26)) s = String.fromCharCode(65 + (n - 1) % 26) + s; return s; }
        const name = b => letters(b[1]) + b[0] + ':' + letters(b[3]) + b[2];
        const isFormula = f => typeof f === 'string' && f.startsWith('=');
        /** The part of what was asked that exists and fits one answer, and whether rows or columns are left out. */
        function clip(q, rows, columns) {
            const w = q.box || [1, 1, rows, columns], r = Math.min(w[2], rows), c = Math.min(w[3], columns);
            const b = [w[0], w[1], Math.min(r, w[0] + q.maxRows - 1), Math.min(c, w[1] + q.maxColumns - 1)];
            return { box: b, moreRows: b[2] < r, moreColumns: b[3] < c, empty: b[0] > rows || b[1] > columns };
        }
        /** Around the cells to write. */
        function around(cells) {
            const r = cells.map(c => c.r), c = cells.map(x => x.c);
            return [Math.min(...r), Math.min(...c), Math.max(...r), Math.max(...c)];
        }
        /** What the cells to write hold now, by address: only the filled ones. */
        function held(q, look) {
            const now = look(around(q.cells)), out = {};
            for (const c of q.cells) { const x = now[c.a]; if (x) out[c.a] = x.f || String(x.v ?? ''); }
            return out;
        }
        function guard(q, look) {
            const now = held(q, look);
            for (const c of q.cells) if ((now[c.a] || '') !== (q.expect[c.a] || '')) throw new Error('changed');
        }
        /**
         * Throws rather than sort another block than the table, b: a title alone over it, or an empty row, is not where it starts.
         * A row that Holo named only has to hold something. `kept`: the app itself leaves that row on top.
         */
        function start(q, look, b, kept) {
            const filled = {};
            for (const a in look([b[0], b[1], Math.min(b[2], b[0] + 9), b[3]])) { const r = a.replace(/\D/g, ''); filled[r] = (filled[r] || 0) + 1; }
            const first = filled[b[0]] || 0, most = Math.max(0, ...Object.values(filled));
            if (first ? first === 1 && most > 1 && !q.row : most && !kept) throw new Error('header:' + name(b));
        }
        const list = now => Object.entries(now).map(([a, x]) => ({ a, v: x.v, f: x.f }));

        /** The open document of this name, with or without its extension; without a name, the only one. */
        function pick(items, name) {
            const names = items.name(), bare = n => n.replace(/\.[^.]+$/, '');
            if (name) {
                // "data.csv" is not "data.xlsx": the exact name first, then one that differs only by its extension.
                const exact = names.indexOf(name), near = names.filter(n => bare(n) === name || n === bare(name));
                if (exact < 0 && near.length > 1) throw new Error('which:' + near.join(', '));
                if (exact < 0 && !near.length) throw new Error('document:' + names.join(', '));
                return items[exact < 0 ? names.indexOf(near[0]) : exact];
            }
            if (!names.length) throw new Error('empty');
            if (names.length > 1) throw new Error('which:' + names.join(', '));
            return items[0];
        }
        function create(q) {
            const app = Application(q.app);
            // Excel may ask the user before it saves in a folder: its new workbook stays unsaved.
            if (q.app === 'com.microsoft.Excel') { app.make({ new: 'workbook' }); return { document: app.activeWorkbook.name() }; }
            const before = app.documents.id();
            app.documents.push(app.Document());
            const id = app.documents.id().find(x => !before.includes(x)), doc = app.documents.byId(id);
            try { doc.save({ in: Path(q.path) }); return { document: q.path.split('/').pop(), path: q.path }; } catch (e) { return { document: doc.name() }; }
        }

        function numbers(q) {
            const app = Application(q.app);
            // Numbers does not always list the document in front first: its window on the screen tells.
            const ids = app.windows.id(), front = q.windows.find(n => ids.includes(n));
            const shown = q.document || (q.hidden && front === undefined) ? pick(app.documents, q.document) : front === undefined ? null : app.windows[ids.indexOf(front)].document();
            if (!shown) throw new Error('empty');
            const doc = app.documents.byId(shown.id()), sheet = doc.activeSheet, names = sheet.tables.name();
            if (!names.length) throw new Error('empty');
            const i = q.table ? names.indexOf(q.table) : names.findIndex((_, k) => { try { return !!sheet.tables[k].selectionRange(); } catch (e) { return false; } });
            if (q.table && i < 0) throw new Error('table:' + names.join(', '));
            const t = sheet.tables[Math.max(0, i)];
            const look = b => {
                const rows = t.rowCount(), columns = t.columnCount(), out = {};
                if (b[0] > rows || b[1] > columns) return out;
                const c = t.ranges[name([b[0], b[1], Math.min(b[2], rows), Math.min(b[3], columns)])].cells;
                const a = c.name(), v = c.value(), f = c.formula();
                a.forEach((x, k) => { if (v[k] !== null || f[k]) out[x] = { v: plain(v[k]), f: f[k] || null }; });
                return out;
            };
            const rows = t.rowCount(), columns = t.columnCount();
            return {
                // The name of a document that was never saved changes by itself.
                at: { id: doc.id(), document: doc.name(), sheet: sheet.name(), table: t.name() }, rows, columns,
                read() {
                    const c = clip(q, rows, columns);
                    return Object.assign(c, { cells: c.empty ? [] : list(look(c.box)), tables: names });
                },
                peek() { return { held: held(q, look) }; },
                write() {
                    guard(q, look);
                    const b = around(q.cells);
                    if (b[2] > rows) t.rowCount = b[2];
                    if (b[3] > columns) t.columnCount = b[3];
                    for (const c of q.cells) {
                        const cell = t.cells[c.a];
                        if (c.text) cell.format = 'text';
                        cell.value = c.v;
                    }
                    return { cells: list(look(b)) };
                },
                format() {
                    const g = t.ranges[name(q.box)];
                    if (q.format) g.format = { number: 'number', currency: 'currency', percent: 'percent', date: 'date and time', text: 'text', automatic: 'automatic' }[q.format];
                    if (q.fill) g.backgroundColor = q.fill.map(x => x * 257);
                    if (q.color) g.textColor = q.color.map(x => x * 257);
                    if (q.align) g.alignment = q.align;
                    return {};
                },
                sort() {
                    const how = { by: t.columns[q.column - 1], direction: q.descending ? 'descending' : 'ascending' };
                    // Numbers leaves its own header rows on top, but knows nothing of a header further down.
                    const own = t.headerRowCount(), b = [q.row || Math.max(own, 1), 1, rows - t.footerRowCount(), columns];
                    start(q, look, b, own && !q.row);
                    const first = b[0] + (q.header ? 1 : 0);
                    if (first > b[2]) throw new Error('header:' + name(b));
                    if (first > own + 1) how.inRows = t.ranges[name([first, 1, b[2], columns])];
                    t.sort(how);
                    return {};
                },
            };
        }

        function excel(q) {
            const app = Application(q.app);
            if (!app.workbooks.length) throw new Error('empty');
            // Hidden, the workbook used last is not one that the user sees: with several open, Holo says which.
            const named = q.document || q.hidden, book = named ? pick(app.workbooks, q.document) : app.activeWorkbook;
            const sheet = named ? book.activeSheet : app.activeSheet, one = a => sheet.ranges[a];
            /** The row and column of each corner of a range, "$A$1:$D$20". */
            const ends = g => g.getAddress().replace(/\$/g, '').split(':').map(a => a.match(/^([A-Z]+)(\d+)$/))
                .map(m => [Number(m[2]), [...m[1]].reduce((n, l) => n * 26 + l.charCodeAt(0) - 64, 0)]);
            const [rows, columns] = ends(sheet.usedRange).pop();
            const look = b => {
                const g = one(name(b)), alone = b[0] === b[2] && b[1] === b[3], out = {};
                const v = alone ? [[g.value()]] : g.value(), f = alone ? [[g.formula()]] : g.formula();
                f.forEach((line, r) => line.forEach((x, c) => {
                    if (x === '' || x === null || x === undefined) return;
                    const a = letters(b[1] + c) + (b[0] + r);
                    out[a] = { v: isFormula(x) && v[r][c] === null ? one(a).stringValue() : plain(v[r][c]), f: isFormula(x) ? x : null };
                }));
                return out;
            };
            return {
                at: { id: book.fullName(), document: book.name(), sheet: sheet.name(), table: '' }, rows, columns,
                read() {
                    const c = clip(q, rows, columns);
                    return Object.assign(c, { cells: c.empty ? [] : list(look(c.box)) });
                },
                peek() { return { held: held(q, look) }; },
                write() {
                    guard(q, look);
                    const b = around(q.cells), width = b[3] - b[1] + 1, height = b[2] - b[0] + 1;
                    if (q.cells.length > 1 && q.cells.length === width * height && !q.cells.some(c => c.text)) {
                        // In one go. The cells come row by row.
                        one(name(b)).formula = Array.from({ length: height }, (_, r) => q.cells.slice(r * width, (r + 1) * width).map(c => c.v));
                    } else {
                        for (const c of q.cells) {
                            const cell = one(c.a);
                            if (c.text) cell.numberFormat = '@';
                            if (isFormula(c.v)) cell.formula = c.v; else cell.value = c.v;
                        }
                    }
                    return { cells: list(look(b)) };
                },
                format() {
                    const g = one(name(q.box));
                    if (q.format) g.numberFormat = { number: '#,##0.00', currency: '#,##0.00 "' + q.currency + '"', percent: '0.00%', date: 'yyyy-mm-dd', text: '@', automatic: 'General' }[q.format];
                    if (q.fill) g.interiorObject.color = q.fill;
                    if (q.color) g.fontObject.color = q.color;
                    if (q.align) g.horizontalAlignment = 'horizontal align ' + q.align;
                    return {};
                },
                sort() {
                    // Excel's region stops at an empty row, and takes in a title right above the table.
                    const row = q.row || 1, key = one(letters(q.column) + row), around = ends(key.currentRegion), end = around[around.length - 1];
                    const b = [row, around[0][1], end[0], end[1]];
                    // What is further down in the same columns may be the table, and this a block above it.
                    const more = () => Object.keys(look([b[2] + 1, b[1], Math.min(rows, b[2] + 200), b[3]])).length;
                    if (b[2] <= row || (!q.row && b[2] < rows && more())) throw new Error('header:' + name(b));
                    start(q, look, b);
                    one(name(b)).sort({ key1: key, order1: q.descending ? 'sort descending' : 'sort ascending', header: q.header ? 'header yes' : 'header no' });
                    return { sorted: name(b) };
                },
            };
        }
        """#
}

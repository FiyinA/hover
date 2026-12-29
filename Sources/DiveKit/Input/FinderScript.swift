/// The one script Hover runs in Finder. It never changes: what to do comes in as JSON on standard input, so nothing Holo
/// or a file's name says is ever run as code.
enum FinderScript {
    static let source = #"""
        ObjC.import('Foundation');
        function run() {
            const data = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
            const q = JSON.parse($.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding).js);
            try { return JSON.stringify(work(q)); } catch (e) { return JSON.stringify({ error: String(e.message || e) }); }
        }
        const plain = s => s.normalize('NFC').toLowerCase();
        /** Finder may spell the accents of a name another way than it was given. */
        const exact = (list, name) => list.find(n => n.normalize('NFC') === name.normalize('NFC'));
        const has = (list, name) => exact(list, name) !== undefined;
        /** Some disks hold README.md beside readme.md: the case only stops mattering when a single name fits. */
        function pick(list, name) {
            const same = list.filter(n => plain(n) === plain(name));
            return exact(same, name) ?? (same.length === 1 ? same[0] : undefined);
        }
        function work(q) {
            const app = Application(q.app);
            const path = f => { const u = f.url(); if (!u) throw new Error('place'); return decodeURIComponent(u.replace(/^file:\/\//, '')); };
            const home = path(app.home());
            /** The folder of the window in front, or the desktop when no window is open. */
            function front() {
                const ids = app.finderWindows.id(), id = q.windows.find(n => ids.includes(n));
                if (id === undefined) { if (q.windows.length) throw new Error('place'); return app.home().folders.byName('Desktop'); }
                try { const f = app.finderWindows.byId(id).target(); path(f); return f; } catch (e) { throw new Error('place'); }
            }
            /** "Photos/2024", "..", "~/Documents": every part must exist. */
            function walk(from, to) {
                let f = from;
                for (const part of to.split('/').filter(p => p && p !== '.')) {
                    if (part === '~') f = app.home();
                    else if (part === '..') f = f.container();
                    else {
                        const names = f.folders.name(), n = pick(names, part);
                        if (n === undefined) throw new Error('folder:' + part);
                        f = f.folders.byName(n);
                    }
                }
                return f;
            }
            /** The system's and the apps' own folders are not for Holo to change. */
            function mine(f) {
                const p = path(f), cloud = home + 'Library/Mobile Documents/';
                if (/^\/(System|Library|Applications|usr|bin|sbin|etc|private\/etc)\//.test(p) || (p.startsWith(home + 'Library/') && !p.startsWith(cloud))) throw new Error('system:' + p);
                return f;
            }
            /** "~/Documents" does not depend on the window in front. */
            const from = to => to.startsWith('~') ? app.home() : front();
            const start = q.in ? walk(from(q.in), q.in) : q.folder ? walk(from(q.folder), q.folder) : front(), here = path(start);
            if (q.at && q.at !== here) throw new Error('changed');
            const names = f => f.items.name();
            /** Finder sorts a folder it had not read yet while it answers: the names must be in one order before and after. */
            function columns(f) {
                for (let i = 0; i < 4; i++) {
                    const all = names(f), n = all.length;
                    if (!n) return { all, kinds: [], sizes: [], dates: [], classes: [] };
                    const kinds = f.items.kind(), sizes = f.items.size(), dates = f.items.modificationDate(), classes = f.items.class();
                    if ([kinds, sizes, dates, classes].every(l => l.length === n) && names(f).join('/') === all.join('/')) return { all, kinds, sizes, dates, classes };
                    delay(0.1);
                }
                throw new Error('changed');
            }
            /** What is really there under the names Holo gave: it may not see the extension. */
            function find(all, asked) {
                const gone = [], found = asked.map(a => {
                    const same = pick(all, a);
                    if (same !== undefined) return same;
                    const stem = all.filter(n => plain(n.replace(/\.[^.]+$/, '')) === plain(a));
                    if (stem.length !== 1) gone.push(a);
                    return stem[0];
                });
                if (gone.length) throw new Error('missing:' + gone.join(', '));
                if (new Set(found).size !== found.length) throw new Error('twice');
                return found;
            }
            function each(list, act) {
                const failed = [];
                let done = 0;
                for (const x of list) try { act(x); done++; } catch (e) { failed.push((x.from || x) + ': ' + (e.message || e)); }
                return { at: here, done: done, failed: failed };
            }
            const tasks = {
                list() {
                    const f = start, { all, kinds, sizes, dates, classes } = columns(f);
                    let items = all.map((name, i) => ({ name: name, kind: kinds[i], folder: classes[i] === 'folder', size: sizes[i], date: dates[i] ? dates[i].getTime() : 0 }))
                        .filter(x => !x.name.startsWith('.') && (!q.match || plain(x.name).includes(plain(q.match))));
                    const total = items.length, by = { name: (a, b) => a.name.localeCompare(b.name, undefined, { numeric: true }), date: (a, b) => b.date - a.date, size: (a, b) => (b.size || 0) - (a.size || 0) };
                    items = items.sort(by[q.sort]).slice(0, q.max);
                    let selected = [];
                    if (!q.folder) try { selected = app.selection().map(x => x.name()).filter(x => all.includes(x)); } catch (e) {}
                    return { at: path(f), total: total, items: items, selected: selected.slice(0, q.max) };
                },
                check() {
                    mine(start);
                    const found = find(names(start), q.names), files = start.files.name();
                    return { at: here, names: found, files: found.filter(n => files.includes(n)) };
                },
                move() {
                    mine(start);
                    const to = mine(walk(start, q.to)), there = path(to), found = find(names(start), q.names);
                    if (there === here) throw new Error('same');
                    const taken = names(to).map(plain), clash = found.filter(n => taken.includes(plain(n)));
                    if (clash.length) throw new Error('taken:' + clash.join(', '));
                    const out = each(found, n => app.move(start.items.byName(n), { to: to, replacing: false }));
                    const left = names(start), now = names(to);
                    return Object.assign(out, { to: there, moved: found.filter(n => has(now, n)), left: found.filter(n => has(now, n) && has(left, n)) });
                },
                rename() {
                    mine(start);
                    const all = names(start), list = find(all, q.names).map((from, i) => ({ from: from, to: q.to[i] }));
                    const wanted = list.map(x => plain(x.to));
                    const clash = list.filter((x, i) => wanted.indexOf(plain(x.to)) !== i || all.some(n => n !== x.from && plain(n) === plain(x.to)));
                    if (clash.length) throw new Error('taken:' + clash.map(x => x.to).join(', '));
                    const out = each(list, x => { start.items.byName(x.from).name = x.to; });
                    const now = names(start);
                    return Object.assign(out, { renamed: list.filter(x => has(now, x.to)) });
                },
                folder() {
                    mine(start);
                    if (names(start).some(n => plain(n) === plain(q.name))) throw new Error('taken:' + q.name);
                    app.make({ new: 'folder', at: start, withProperties: { name: q.name } });
                    return { at: here, made: has(names(start), q.name) };
                },
                trash() {
                    mine(start);
                    const found = find(names(start), q.names), out = each(found, n => app.delete(start.items.byName(n)));
                    const left = names(start);
                    return Object.assign(out, { gone: found.filter(n => !has(left, n)) });
                },
            };
            return tasks[q.do]();
        }
        """#
}

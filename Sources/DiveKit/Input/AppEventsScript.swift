/// The one script Hover runs in the apps of `AppEvents`. It never changes: what to do comes in as
/// JSON on standard input, so nothing Holo, a note or a mail says is ever run as code. It never brings the app to the front.
enum AppEventsScript {
    static let source = #"""
        ObjC.import('Foundation');
        function run() {
            const data = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
            const q = JSON.parse($.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding).js);
            try { return JSON.stringify(tasks[q.do](Application(q.app), q)); } catch (e) { return JSON.stringify({ error: String(e.message || e) }); }
        }
        const two = n => String(n).padStart(2, '0');
        const day = d => d.getFullYear() + '-' + two(d.getMonth() + 1) + '-' + two(d.getDate());
        const when = d => d ? day(d) + ' ' + two(d.getHours()) + ':' + two(d.getMinutes()) : '';
        /** [year, month, day, hour, minute], in the user's own time. */
        const date = p => new Date(p[0], p[1] - 1, p[2], p[3] || 0, p[4] || 0);
        const next = p => new Date(p[0], p[1] - 1, p[2] + 1);
        const holds = (text, match) => !match || String(text || '').toLowerCase().includes(match.toLowerCase());
        /** The one item of this exact name. */
        function named(items, name) {
            const names = items.name(), at = names.flatMap((n, i) => n === name ? [i] : []);
            if (!at.length) throw new Error('none:' + name);
            if (at.length > 1) throw new Error('several:' + name);
            return items[at[0]];
        }
        /** The open document of this title, or the only one with a text. */
        function open(app, title) {
            const names = app.documents.name(), texts = app.documents.text();
            if (title) {
                // Few people say the ending of a file.
                const near = names.includes(title) ? [title] : names.filter(n => n.replace(/\.\w+$/, '') === title);
                if (near.length > 1) throw new Error('which:' + near.join(', '));
                if (!near.length && names.length) throw new Error('titles:' + names.slice(0, 20).join(', '));
                if (!near.length) throw new Error('nothing');
                return named(app.documents, near[0]);
            }
            // The blank document TextEdit starts with is nobody's.
            const all = names.map((_, i) => i), filled = all.filter(i => texts[i]), at = filled.length ? filled : all;
            if (!at.length) throw new Error('nothing');
            if (at.length > 1) throw new Error('which:' + at.slice(0, 20).map(i => names[i]).join(', '));
            return app.documents[at[0]];
        }
        const cut = (rows, q) => ({ items: rows.slice(0, q.max), more: rows.length > q.max });
        function playing(app) {
            const out = { state: app.playerState() };
            try { const t = app.currentTrack; out.track = t.name(); out.artist = t.artist(); } catch (e) { }
            return out;
        }
        const tasks = {
            list_events(app, q) {
                const from = date(q.from), to = next(q.to), rows = [];
                for (const c of app.calendars()) {
                    const found = c.events.whose({ _and: [{ startDate: { _lessThan: to } }, { endDate: { _greaterThan: from } }] });
                    const titles = found.summary();
                    if (!titles.length) continue;
                    const starts = found.startDate(), ends = found.endDate(), places = found.location(), calendar = c.name();
                    titles.forEach((title, i) => {
                        if (holds(title, q.match)) rows.push({ at: starts[i].getTime(), title, start: when(starts[i]), end: when(ends[i]), location: places[i] || '', calendar });
                    });
                }
                return cut(rows.sort((a, b) => a.at - b.at), q);
            },
            add_event(app, q) {
                let calendar;
                if (q.calendar) {
                    calendar = named(app.calendars, q.calendar);
                    if (!calendar.writable()) throw new Error('readonly:' + q.calendar);
                } else {
                    const at = app.calendars.writable().indexOf(true);
                    if (at < 0) throw new Error('no calendar can be changed');
                    calendar = app.calendars[at];
                }
                const whole = q.start.length === 3;
                const p = { summary: q.title, startDate: date(q.start), endDate: whole ? next(q.end) : date(q.end) };
                if (whole) p.alldayEvent = true;
                if (q.location) p.location = q.location;
                if (q.notes) p.description = q.notes;
                const e = app.Event(p);
                calendar.events.push(e);
                return whole
                    ? { title: e.summary(), start: day(date(q.start)), end: day(date(q.end)), calendar: calendar.name() }
                    : { title: e.summary(), start: when(e.startDate()), end: when(e.endDate()), calendar: calendar.name() };
            },
            list_reminders(app, q) {
                const lists = q.list ? [named(app.lists, q.list)] : app.lists(), rows = [];
                for (const l of lists) {
                    const open = l.reminders.whose({ completed: false }), titles = open.name();
                    if (!titles.length) continue;
                    const dues = open.dueDate(), list = l.name();
                    titles.forEach((title, i) => { if (holds(title, q.match)) rows.push({ title, due: when(dues[i]), list }); });
                }
                return cut(rows.sort((a, b) => (a.due || '9').localeCompare(b.due || '9')), q);
            },
            add_reminder(app, q) {
                const list = q.list ? named(app.lists, q.list) : app.defaultList(), p = { name: q.title };
                if (q.notes) p.body = q.notes;
                if (q.due) p[q.due.length === 3 ? 'alldayDueDate' : 'dueDate'] = date(q.due);
                const r = app.Reminder(p);
                list.reminders.push(r);
                return { title: r.name(), due: q.due ? (q.due.length === 3 ? day(date(q.due)) : when(r.dueDate())) : '', list: list.name() };
            },
            complete_reminder(app, q) {
                const lists = q.list ? [named(app.lists, q.list)] : app.lists();
                const found = lists.flatMap(l => l.reminders.whose({ _and: [{ completed: false }, { name: q.title }] })());
                if (!found.length) throw new Error('none:' + q.title);
                if (found.length > 1) throw new Error('several:' + q.title);
                found[0].completed = true;
                return { title: q.title };
            },
            list_notes(app, q) {
                const titles = app.notes.name(), dates = app.notes.modificationDate(), ids = app.notes.id();
                const rows = titles.map((title, i) => ({ title, id: ids[i], at: dates[i] ? dates[i].getTime() : 0, changed: when(dates[i]) }))
                    .filter(r => holds(r.title, q.match)).sort((a, b) => b.at - a.at);
                const out = cut(rows, q);
                for (const r of out.items) { try { r.folder = app.notes.byId(r.id).container().name(); } catch (e) { } delete r.id; }
                return out;
            },
            read_note(app, q) {
                const n = named(app.notes, q.title);
                if (n.passwordProtected()) throw new Error('locked');
                const text = n.plaintext();
                return { title: n.name(), date: when(n.modificationDate()), text: text.slice(0, q.maxText), more: text.length > q.maxText };
            },
            add_note(app, q) {
                const n = app.Note({ body: q.html });
                app.defaultAccount().defaultFolder().notes.push(n);
                return { title: n.name() };
            },
            read_document(app, q) {
                const d = open(app, q.title), text = d.text();
                return { title: d.name(), text: text.slice(0, q.maxText), more: text.length > q.maxText };
            },
            new_document(app, q) {
                // Another document may hold the same text: the new one also has a new name.
                const before = app.documents.name();
                app.documents.push(app.Document({ text: q.text }));
                const names = app.documents.name(), at = app.documents.text().findIndex((t, i) => t === q.text && !before.includes(names[i]));
                if (at < 0) return {};
                try { app.documents[at].save({ in: Path(q.path) }); return { path: q.path }; } catch (e) { return {}; }
            },
            append_document(app, q) {
                const d = open(app, q.title), text = d.text();
                // Changes that the user has not saved stay theirs to save, and a document without a file would open a panel.
                let saved = !!d.path() && !d.modified();
                // At its end: setting the whole text would drop the bold, the links and the pictures of what is there.
                d.text.paragraphs.push(app.Paragraph({}, (text && !text.endsWith('\n') ? '\n' : '') + q.text));
                if (d.text() === text) throw new Error('the text was not added');
                if (saved) try { d.save(); } catch (e) { saved = false; }
                return { title: d.name(), saved: saved };
            },
            list_mail(app, q) {
                const filters = [];
                if (q.unread) filters.push({ readStatus: false });
                if (q.match) filters.push({ _or: [{ subject: { _contains: q.match } }, { sender: { _contains: q.match } }] });
                const all = app.inbox.messages, box = filters.length ? all.whose(filters.length > 1 ? { _and: filters } : filters[0]) : all;
                const total = box.length, items = [];
                for (let i = 0; i < Math.min(total, q.max); i++) {
                    const m = box[i];
                    items.push({ id: m.id(), date: when(m.dateReceived()), from: m.sender(), title: m.subject(), unread: !m.readStatus() });
                }
                return { items, more: total > q.max };
            },
            read_mail(app, q) {
                const m = app.inbox.messages.byId(q.id), text = m.content() || '';
                return { title: m.subject(), from: m.sender(), date: when(m.dateReceived()), text: text.slice(0, q.maxText), more: text.length > q.maxText };
            },
            draft_mail(app, q) {
                const m = app.OutgoingMessage({ subject: q.subject, content: q.text, visible: true });
                app.outgoingMessages.push(m);
                for (const address of q.to) m.toRecipients.push(app.Recipient({ address }));
                return {};
            },
            find_contact(app, q) {
                const found = app.people.whose({ _or: [{ name: { _contains: q.match } }, { organization: { _contains: q.match } }] })();
                const items = found.slice(0, q.max).map(p => ({
                    title: p.name(), company: p.organization() || '', emails: p.emails.value().join(', '), phones: p.phones.value().join(', ')
                }));
                return { items, more: found.length > q.max };
            },
            add_contact(app, q) {
                const name = [q.first, q.last].filter(x => x).join(' ');
                if (app.people.whose({ name })().length) throw new Error('exists:' + name);
                const p = { firstName: q.first };
                if (q.last) p.lastName = q.last;
                if (q.company) p.organization = q.company;
                if (q.notes) p.note = q.notes;
                const person = app.Person(p);
                app.people.push(person);
                if (q.email) person.emails.push(app.Email({ label: 'work', value: q.email }));
                if (q.phone) person.phones.push(app.Phone({ label: 'mobile', value: q.phone }));
                app.save();
                return { title: person.name() };
            },
            list_albums: (app, q) => cut(app.albums.name().filter(n => holds(n, q.match)).map(title => ({ title })), q),
            find_photos(app, q) {
                const found = app.search({ for: q.match }) || [];
                const items = found.slice(0, q.max).map(p => ({ id: p.id(), title: p.name() || p.filename(), date: when(p.date()) }));
                return { items, more: found.length > q.max };
            },
            new_album(app, q) {
                if (app.albums.name().includes(q.title)) throw new Error('exists:' + q.title);
                const photos = q.ids.map(id => app.mediaItems.byId(id));
                photos.forEach(p => p.id());
                const album = app.make({ new: 'album', named: q.title });
                app.add(photos, { to: album });
                return { title: album.name(), count: album.mediaItems.length };
            },
            list_shortcuts: (app, q) => cut(app.shortcuts.name().filter(n => holds(n, q.match)).map(title => ({ title })), q),
            run_shortcut(app, q) {
                const s = named(app.shortcuts, q.title), out = q.input ? s.run({ withInput: q.input }) : s.run();
                const text = out === null || out === undefined ? '' : (Array.isArray(out) ? out : [out]).map(String).join('\n');
                return { title: q.title, text: text.slice(0, q.maxText) };
            },
            now_playing: app => playing(app),
            control_music(app, q) {
                ({ play: () => app.play(), pause: () => app.pause(), next: () => app.nextTrack(), previous: () => app.previousTrack() })[q.action]();
                delay(0.4);
                return playing(app);
            },
        };
        """#
}

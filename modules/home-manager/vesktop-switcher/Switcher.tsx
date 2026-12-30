/* SPDX-License-Identifier: GPL-3.0-or-later */

import { classNameFactory } from "@utils/css";
import { GuildReadStateStore, React, SelectedGuildStore, useEffect, useMemo, useRef, useState, useStateFromStores } from "@webpack/common";

import { actionItems, Controls } from "./actions";
import { browseSections, collectItems, FREQUENT, guildUnreads, homeSections, Item, Kind, markRead, navigate, pendingItems, search, Section } from "./items";

const cl = classNameFactory("vc-fsw-");

const SYMBOL: Record<Kind, string> = { dm: "@", text: "#", voice: "🔊", thread: "↳", guild: "", action: "⌘" };

/** undefined: everything, null: DMs, string: one server */
export type Scope = { guildId: string | null; name: string; } | undefined;

function Icon({ src, name }: { src?: string; name: string; }) {
    return src
        ? <img className={cl("icon")} src={src} alt="" />
        : <span className={cl("icon")}>{name.slice(0, 2)}</span>;
}

function Row({ item, order, selected, showServer, onHover, onPick, onMarkRead }: {
    item: Item;
    /** Place in the list, for rows arriving one after another */
    order: number;
    selected: boolean;
    showServer: boolean;
    onHover(): void;
    onPick(): void;
    onMarkRead(): void;
}) {
    const ref = useRef<HTMLDivElement>(null);
    useEffect(() => {
        if (selected) ref.current?.scrollIntoView({ block: "nearest", behavior: "smooth" });
    }, [selected]);

    const hasIcon = item.kind === "dm" || item.kind === "guild";
    const context = item.kind === "guild" ? "Server" : [item.guildName, item.category].filter(Boolean).join(" › ");

    return (
        <div
            ref={ref}
            role="option"
            aria-selected={selected}
            className={cl("row", { selected, unread: item.unread || item.mentions > 0 })}
            style={{ "--fsw-order": Math.min(order, 12) } as React.CSSProperties}
            // mousemove, not mouseenter: rows scrolling under a still pointer must not steal the selection
            onMouseMove={onHover}
            onClick={onPick}
        >
            <span className={cl("dot")} />
            {hasIcon
                ? <Icon src={item.icon} name={item.name} />
                : <span className={cl("symbol")}>{SYMBOL[item.kind]}</span>}
            <span className={cl("name")}>{item.name}</span>
            {showServer && context && <span className={cl("context")}>{context}</span>}
            {item.mentions > 0 && <span className={cl("mentions")}>{item.mentions}</span>}
            {(item.unread || item.mentions > 0) && (
                <button
                    className={cl("check")}
                    aria-label={`Mark ${item.name} as read`}
                    title="Mark as read"
                    tabIndex={-1}
                    onClick={e => {
                        e.stopPropagation();
                        onMarkRead();
                    }}
                >
                    ✓
                </button>
            )}
        </div>
    );
}

interface Props {
    onClose?(): void;
    /** Set when it fills the home page instead of floating over the chat */
    page?: { requests: number; openFriends(): void; };
    /** Start already scoped to a server or DMs */
    initialScope?: Scope;
}

export function Switcher({ onClose, page, initialScope }: Props) {
    const [query, setQuery] = useState("");
    const [scope, setScope] = useState<Scope>(initialScope);
    const [selectedKey, setSelectedKey] = useState<string>();
    const input = useRef<HTMLInputElement>(null);
    const results = useRef<HTMLDivElement>(null);
    const cursor = useRef<HTMLDivElement>(null);

    // Changes whenever anything becomes read or unread, so the list stays live
    const version = useStateFromStores([GuildReadStateStore], () => GuildReadStateStore.getStoreChangeSentinel());
    const [marked, setMarked] = useState(0);
    const items = useMemo(collectItems, [version, marked]);
    const [confirming, setConfirming] = useState(false);

    const sections = useMemo<Section[]>(() => {
        const inScope = !scope ? items
            : scope.guildId === null ? items.filter(i => i.kind === "dm")
                : items.filter(i => i.guildId === scope.guildId && i.kind !== "guild");
        if (query.trim()) {
            const pool = !scope ? [...inScope, ...actionItems(page?.openFriends)] : inScope;
            return [{ title: "", items: search(pool, query.trim(), 60) }];
        }
        return scope ? browseSections(items, scope.guildId) : homeSections(items);
    }, [items, query, scope, page?.openFriends]);

    const rows = useMemo(() => sections.flatMap(s => s.items), [sections]);
    // Tracked by key, so a new message reordering the list does not move the selection
    const index = Math.max(0, rows.findIndex(i => i.key === selectedKey));
    const current = rows[index];

    useEffect(() => input.current?.focus(), []);

    // One highlight that slides to the selected row, instead of each row
    // lighting up by itself. Set directly, so moving it does not render again.
    React.useLayoutEffect(() => {
        const row = results.current?.querySelector<HTMLElement>("[aria-selected=true]");
        const pill = cursor.current;
        if (!pill) return;
        pill.style.opacity = row ? "1" : "0";
        if (!row) return;
        pill.style.height = `${row.offsetHeight}px`;
        pill.style.transform = `translateY(${row.offsetTop}px)`;
    }, [current?.key, rows]);

    useEffect(() => {
        if (!confirming) return;
        const timeout = setTimeout(() => setConfirming(false), 4000);
        return () => clearTimeout(timeout);
    }, [confirming]);

    // What "mark all" covers: the server being browsed, or everything shown as unread
    const markable = useMemo(() => {
        if (scope?.guildId) return guildUnreads(items, scope.guildId);
        return pendingItems(items).filter(i => !scope || i.kind === "dm");
    }, [items, scope]);

    function reset(nextScope: Scope) {
        setScope(nextScope);
        setConfirming(false);
        setQuery("");
        setSelectedKey(undefined);
        input.current?.focus();
    }

    function pick(item?: Item) {
        if (!item) return;
        onClose?.();
        navigate(item);
    }

    function mark(targets: Item[]) {
        markRead(targets);
        setMarked(n => n + 1);
        input.current?.focus();
    }

    function markOne(item?: Item) {
        if (!item) return;
        // Read channels leave the unread list, so step to a neighbour instead of jumping to the top
        if (item === current) setSelectedKey((rows[index + 1] ?? rows[index - 1])?.key);
        if (query || scope) setSelectedKey(item.key);
        mark(item.kind === "guild" ? guildUnreads(items, item.guildId!) : [item]);
    }

    // There is no undo, so it takes a second press
    function markAll() {
        if (!markable.length) return;
        if (confirming) mark(markable);
        setConfirming(!confirming);
        input.current?.focus();
    }

    function browse(item?: Item) {
        if (item?.guildId) return reset({ guildId: item.guildId, name: item.guildName });
        if (item?.kind === "dm") return reset({ guildId: null, name: "Direct messages" });
        const server = items.find(i => i.kind === "guild" && i.guildId === SelectedGuildStore.getGuildId());
        if (server) reset({ guildId: server.guildId!, name: server.name });
    }

    function move(by: number) {
        if (rows.length) setSelectedKey(rows[(index + by + rows.length) % rows.length].key);
    }

    function jumpSection(by: number) {
        const starts = sections.map(s => s.items[0]?.key).filter(Boolean);
        const at = sections.findIndex(s => s.items.includes(current));
        if (starts.length) setSelectedKey(starts[(at + by + starts.length) % starts.length]);
    }

    function onKeyDown(e: React.KeyboardEvent) {
        if (e.nativeEvent.isComposing) return;
        const actions: Record<string, () => void> = {
            ArrowDown: () => e.ctrlKey ? jumpSection(1) : move(1),
            ArrowUp: () => e.ctrlKey ? jumpSection(-1) : move(-1),
            Enter: () => !e.shiftKey ? pick(current) : e.ctrlKey ? markAll() : markOne(current),
            Tab: () => e.shiftKey ? reset(undefined) : browse(current),
            Escape: () => scope ? reset(undefined) : page ? setQuery("") : onClose?.()
        };
        if (e.key === "Backspace" && !query && scope) actions.Backspace = () => reset(undefined);
        if (!actions[e.key]) return;
        e.preventDefault();
        e.stopPropagation();
        actions[e.key]();
    }

    return (
        <div className={cl("root", { page })} role={page ? "search" : "dialog"} aria-label="Switcher" onKeyDown={onKeyDown}>
            <div className={cl("search")}>
                {scope && <button className={cl("scope")} onClick={() => reset(undefined)}>{scope.name} ✕</button>}
                <input
                    ref={input}
                    className={cl("input")}
                    value={query}
                    placeholder={scope ? "Find a channel" : "Where to?"}
                    aria-label="Search servers, channels and people"
                    spellCheck={false}
                    onChange={e => {
                        setQuery(e.currentTarget.value);
                        setSelectedKey(undefined);
                    }}
                />
                {page && (
                    <button className={cl("friends")} onClick={page.openFriends}>
                        Friends
                        {page.requests > 0 && <span className={cl("mentions")}>{page.requests}</span>}
                    </button>
                )}
                <Controls onClose={onClose} />
            </div>
            <div ref={results} className={cl("results")} role="listbox">
                <div ref={cursor} className={cl("cursor")} />
                {sections.map(section => (
                    <div key={section.items[0]?.guildId + section.title} className={cl("section")}>
                        {section.title && (
                            <div className={cl("title")}>
                                {section.icon && <Icon src={section.icon} name={section.title} />}
                                {section.title}
                                {!scope && section.title !== FREQUENT && (
                                    <button
                                        className={cl("mark")}
                                        tabIndex={-1}
                                        onClick={() => mark(section.items[0].guildId ? guildUnreads(items, section.items[0].guildId) : section.items)}
                                    >
                                        Mark as read
                                    </button>
                                )}
                            </div>
                        )}
                        {section.items.map(item => (
                            <Row
                                key={item.key}
                                item={item}
                                order={rows.indexOf(item)}
                                selected={item === current}
                                showServer={!section.title || section.title === FREQUENT}
                                onHover={() => item !== current && setSelectedKey(item.key)}
                                onPick={() => pick(item)}
                                onMarkRead={() => markOne(item)}
                            />
                        ))}
                    </div>
                ))}
                {!rows.length && <div className={cl("empty")}>{query ? "Nothing matches" : "All caught up"}</div>}
            </div>
            <div className={cl("hints")}>
                <span><kbd>↵</kbd> open</span>
                <span><kbd>Shift ↵</kbd> mark read</span>
                <span><kbd>Tab</kbd> browse server</span>
                <span><kbd>Ctrl ↑↓</kbd> next group</span>
                <span><kbd>#</kbd> <kbd>@</kbd> <kbd>!</kbd> <kbd>*</kbd> filter</span>
                {markable.length > 0 && (
                    <button
                        className={cl("mark", "all", { confirming })}
                        title="Ctrl+Shift+Enter"
                        tabIndex={-1}
                        onClick={markAll}
                    >
                        {confirming ? `Mark ${markable.length} as read?` : scope ? `Mark ${scope.name} as read` : "Mark all as read"}
                    </button>
                )}
            </div>
        </div>
    );
}

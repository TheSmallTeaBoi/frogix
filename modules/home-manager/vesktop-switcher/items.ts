/* SPDX-License-Identifier: GPL-3.0-or-later */

import { Channel, Guild } from "@vencord/discord-types";
import { ChannelStore, FluxDispatcher, GuildChannelStore, GuildStore, IconUtils, NavigationRouter, PermissionsBits, PermissionStore, PrivateChannelSortStore, ReadStateStore, RelationshipStore, SelectedChannelStore, SelectedGuildStore, SortedGuildStore, ActiveJoinedThreadsStore, UserGuildSettingsStore, UserStore } from "@webpack/common";

import { visits } from "./visits";

export const RECENTS_KEY = "FrogixSwitcher_recents";
export const FREQUENT = "Frequent";
/** Channel ids, most recently visited first */
export const recents: string[] = [];

/** Mostly visits: the last channel visited only beats ones visited up to four times as much */
function habit(id: string) {
    const recent = recents.indexOf(id);
    return visits(id) + (recent < 0 ? 0 : 2 * (1 - recent / 30));
}

export type Kind = "dm" | "text" | "voice" | "thread" | "guild" | "action";

export interface Item {
    key: string;
    kind: Kind;
    name: string;
    /** Extra words that should find this item, e.g. a username behind a nickname */
    aliases: string;
    guildId?: string;
    guildName: string;
    category: string;
    icon?: string;
    unread: boolean;
    /** Like unread, but also true for muted and mentions-only channels */
    unreadRaw: boolean;
    mentions: number;
    channel?: Channel;
    /** Present on kind === "action" items */
    run?(): void;
}

export interface Section {
    title: string;
    icon?: string;
    items: Item[];
}

// Discord's UnreadSetting.ONLY_MENTIONS
const ONLY_MENTIONS = 2;

function isUnread(channel: Channel) {
    if (!ReadStateStore.hasUnread(channel.id)) return false;
    const guildId = channel.guild_id;
    if (!guildId) return !UserGuildSettingsStore.isChannelMuted(null, channel.id);
    if (UserGuildSettingsStore.isGuildOrCategoryOrChannelMuted(guildId, channel.id)) return false;
    if (UserGuildSettingsStore.isOptInEnabled(guildId) && !UserGuildSettingsStore.isChannelRecordOrParentOptedIn(channel)) return false;
    return UserGuildSettingsStore.resolveUnreadSetting(channel) !== ONLY_MENTIONS;
}

const guildIcon = (guild: Guild) => guild.icon
    ? IconUtils.getGuildIconURL({ id: guild.id, icon: guild.icon, size: 48 })
    : undefined;

function dmItem(channel: Channel): Item {
    const users = channel.recipients.map(id => UserStore.getUser(id)).filter(Boolean);
    const names = users.map(u => RelationshipStore.getNickname(u.id) ?? (u as any).globalName ?? u.username);
    return {
        key: channel.id,
        kind: "dm",
        name: channel.name || names.join(", ") || "Unnamed",
        aliases: users.map(u => `${u.username} ${(u as any).globalName ?? ""}`).join(" "),
        guildName: "",
        category: "",
        icon: channel.isDM()
            ? users[0] && IconUtils.getUserAvatarURL(users[0], false, 48)
            : IconUtils.getChannelIconURL({ id: channel.id, icon: channel.icon, size: 48 }),
        unread: isUnread(channel),
        unreadRaw: ReadStateStore.hasUnread(channel.id),
        mentions: ReadStateStore.getMentionCount(channel.id),
        channel
    };
}

function channelItem(channel: Channel, guild: Guild): Item {
    const parent = channel.parent_id ? ChannelStore.getChannel(channel.parent_id) : undefined;
    return {
        key: channel.id,
        kind: channel.isThread() ? "thread" : channel.isGuildVocal() ? "voice" : "text",
        name: channel.name,
        aliases: "",
        guildId: guild.id,
        guildName: guild.name,
        category: parent?.name ?? "",
        icon: guildIcon(guild),
        unread: isUnread(channel),
        unreadRaw: ReadStateStore.hasUnread(channel.id),
        mentions: ReadStateStore.getMentionCount(channel.id),
        channel
    };
}

const canView = (channel: Channel) => PermissionStore.can(PermissionsBits.VIEW_CHANNEL, channel);

/** A server's channels in the order Discord lists them: by category, text before voice */
function guildChannels(guildId: string): Channel[] {
    const all = GuildChannelStore.getChannels(guildId);
    const text = all.SELECTABLE.map(c => c.channel);
    const voice = all.VOCAL.map(c => c.channel);
    const position = (c: Channel) => c.parent_id ? ChannelStore.getChannel(c.parent_id)?.position ?? 0 : -1;
    return [...new Set([...text, ...voice])]
        .filter(canView)
        .map((channel, i) => ({ channel, i, category: position(channel) }))
        .sort((a, b) => a.category - b.category || a.i - b.i)
        .map(e => e.channel);
}

function guildThreads(guildId: string): Channel[] {
    return Object.values(ActiveJoinedThreadsStore.getActiveJoinedThreadsForGuild(guildId))
        .flatMap(threads => Object.values(threads))
        .map(t => t.channel);
}

export function collectItems(): Item[] {
    const dms = PrivateChannelSortStore.getPrivateChannelIds()
        .map(id => ChannelStore.getChannel(id))
        .filter(Boolean)
        .map(dmItem);

    const guilds = SortedGuildStore.getFlattenedGuildIds()
        .map(id => GuildStore.getGuild(id))
        .filter(Boolean)
        .flatMap(guild => {
            const channels = [...guildChannels(guild.id), ...guildThreads(guild.id)].map(c => channelItem(c, guild));
            const self: Item = {
                key: `guild-${guild.id}`,
                kind: "guild",
                name: guild.name,
                aliases: "",
                guildId: guild.id,
                guildName: guild.name,
                category: "",
                icon: guildIcon(guild),
                unread: channels.some(c => c.unread),
                unreadRaw: channels.some(c => c.unreadRaw),
                mentions: channels.reduce((n, c) => n + c.mentions, 0)
            };
            return [self, ...channels];
        });

    return [...dms, ...guilds];
}

function groupBy(items: Item[], title: (item: Item) => string, withIcon: boolean): Section[] {
    const sections = new Map<string, Section>();
    for (const item of items) {
        const id = withIcon ? item.guildId ?? "" : title(item);
        if (!sections.has(id)) sections.set(id, { title: title(item), icon: withIcon ? item.icon : undefined, items: [] });
        sections.get(id)!.items.push(item);
    }
    return [...sections.values()];
}

/** With nothing typed: unreads by server, then the usual channels. Most visited first. */
export function homeSections(items: Item[]): Section[] {
    const currentGuild = SelectedGuildStore.getGuildId();
    const currentChannel = SelectedChannelStore.getChannelId();
    const pending = items.filter(i => i.kind !== "guild" && i.key !== currentChannel && (i.unread || i.mentions > 0));

    const unreadDms = pending.filter(i => i.kind === "dm").sort((a, b) => habit(b.key) - habit(a.key));
    const unreadGuilds = groupBy(pending.filter(i => i.kind !== "dm"), i => i.guildName, true);
    const weight = (s: Section) => s.items[0].guildId === currentGuild ? 2 : s.items.some(i => i.mentions) ? 1 : 0;
    unreadGuilds.sort((a, b) => weight(b) - weight(a) || visits(b.items[0].guildId) - visits(a.items[0].guildId));

    const shown = new Set(pending.map(i => i.key));
    const frequent = items
        .filter(i => i.kind !== "guild" && i.key !== currentChannel && !shown.has(i.key))
        .map(item => ({ item, habit: habit(item.key) }))
        .filter(e => e.habit > 0)
        .sort((a, b) => b.habit - a.habit)
        .slice(0, 8)
        .map(e => e.item);

    return [
        { title: "Direct messages", items: unreadDms },
        ...unreadGuilds,
        { title: FREQUENT, items: frequent }
    ].filter(s => s.items.length);
}

/** One server's channels by category, or every DM when guildId is null */
export function browseSections(items: Item[], guildId: string | null): Section[] {
    if (guildId === null) return [{ title: "Direct messages", items: items.filter(i => i.kind === "dm") }];
    const inGuild = items.filter(i => i.guildId === guildId && i.kind !== "guild");
    const threads = inGuild.filter(i => i.kind === "thread");
    return [
        ...groupBy(inGuild.filter(i => i.kind !== "thread"), i => i.category || "No category", false),
        { title: "Threads", items: threads }
    ].filter(s => s.items.length);
}

const normalize = (s: string) => s.normalize("NFD").replace(/\p{Diacritic}/gu, "").toLowerCase();

function matchWord(word: string, text: string) {
    const at = text.indexOf(word);
    if (at === 0) return text.length === word.length ? 100 : 80;
    if (at > 0) return /[\p{L}\p{N}]/u.test(text[at - 1]) ? 40 : 60;
    return 0;
}

/** Letters in order but not adjacent, e.g. "gnrl" for "general" */
function matchLoose(word: string, text: string) {
    let at = -1;
    for (const char of word) {
        at = text.indexOf(char, at + 1);
        if (at < 0) return 0;
    }
    return 10;
}

const PREFIXES: Record<string, Kind[]> = {
    "#": ["text", "thread"],
    "@": ["dm"],
    "!": ["voice"],
    "*": ["guild"]
};

/** Every typed word has to match the name, category or server, so "place floor" works */
export function search(items: Item[], query: string, limit: number): Item[] {
    const kinds = PREFIXES[query[0]];
    const words = normalize(kinds ? query.slice(1) : query).split(/\s+/).filter(Boolean);

    return items
        .filter(item => !kinds || kinds.includes(item.kind))
        .map((item, order) => {
            const name = normalize(item.name);
            const aliases = normalize(item.aliases);
            const context = item.kind === "guild" ? "" : normalize(`${item.category} ${item.guildName}`);
            let score = 1;
            for (const word of words) {
                const best = Math.max(
                    matchWord(word, name),
                    matchWord(word, aliases) * 0.8,
                    matchWord(word, context) * 0.3,
                    word.length > 2 ? matchLoose(word, name) : 0
                );
                if (!best) return { item, order, score: 0 };
                score += best;
            }
            // Enough to lift a favourite one kind of match (see matchWord), not to bury an exact name.
            // The server counts a little, to sort channels that were never opened.
            const usual = item.kind === "guild" ? visits(item.guildId) : habit(item.key) + visits(item.guildId) / 4;
            score += Math.min(30, 3 * usual);
            if (item.mentions) score += 15;
            else if (item.unread) score += 8;
            return { item, order, score };
        })
        .filter(r => r.score > 0)
        .sort((a, b) => b.score - a.score || a.order - b.order)
        .slice(0, limit)
        .map(r => r.item);
}

export function navigate(item: Item) {
    if (item.run) return item.run();
    // Not ChannelRouter.transitionToChannel: Discord moved the code Vencord 1.15.20
    // looks for, so it is undefined (seen 2026-12-24). This handles channels,
    // threads and DMs alike.
    NavigationRouter.transitionToGuild(item.guildId ?? "@me", item.channel?.id);
}

/** Everything the switcher shows as unread, so not muted channels */
export const pendingItems = (items: Item[]) => items.filter(i => i.kind !== "guild" && (i.unread || i.mentions > 0));

/** Every unread channel in a server, muted ones included, like Discord's own "Mark As Read" */
export const guildUnreads = (items: Item[], guildId: string) =>
    items.filter(i => i.guildId === guildId && i.kind !== "guild" && (i.unreadRaw || i.mentions > 0));

/** Discord sends these to the server itself, in batches */
export function markRead(items: Item[]) {
    if (!items.length) return;
    FluxDispatcher.dispatch({
        type: "BULK_ACK",
        context: "APP",
        channels: items.map(item => ({
            channelId: item.key,
            messageId: ReadStateStore.lastMessageId(item.key),
            readStateType: 0
        }))
    });
}

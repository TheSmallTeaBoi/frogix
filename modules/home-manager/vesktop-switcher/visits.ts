/* SPDX-License-Identifier: GPL-3.0-or-later */

import * as DataStore from "@api/DataStore";
import { FluxStore } from "@vencord/discord-types";
import { findStoreLazy } from "@webpack";

/** Only visits this recent count */
const WINDOW_DAYS = 14;
const DAY = 24 * 60 * 60 * 1000;
const KEY = "FrogixSwitcher_visits";

// Discord's own history, synced with the account. It keeps just the last 10 visit
// times of each server and channel, too few to rank busy ones, hence the log below.
// It does cover other devices and the time before this log existed.
const FrecencyStore = findStoreLazy("FrecencyStore") as FluxStore & {
    frecencyWithoutFetchingLatest: { usageHistory: Record<string, { recentUses: number[]; } | undefined>; };
    getScoreWithoutFetchingLatest(id: string): number;
};

/** Visits per day (days since 1970) for each server and channel id */
type Log = Record<string, Record<number, number>>;
let log: Log = {};
let lastChannel: string | null = null;
let lastGuild: string | null = null;
let loaded = false;

const today = () => Math.floor(Date.now() / DAY);

function add(id: string, day: number, count: number) {
    const days = log[id] ??= {};
    days[day] = (days[day] ?? 0) + count;
}

export async function loadVisits() {
    const saved = await DataStore.get<Log>(KEY) ?? {};
    const oldest = today() - WINDOW_DAYS;
    // Added to the log, not replacing it: channels may have been opened while this loaded
    for (const [id, days] of Object.entries(saved))
        for (const [day, count] of Object.entries(days))
            if (Number(day) > oldest) add(id, Number(day), count);
    loaded = true;
}

/** Counts arriving somewhere, not staying there */
export function trackVisit(guildId?: string | null, channelId?: string | null) {
    const newChannel = channelId && channelId !== lastChannel;
    const newGuild = guildId && guildId !== lastGuild;
    lastChannel = channelId ?? null;
    lastGuild = guildId ?? null;
    if (newChannel) add(channelId, today(), 1);
    if (newGuild) add(guildId, today(), 1);
    // Saving before the old log is in would erase it
    if (loaded && (newChannel || newGuild)) DataStore.set(KEY, log);
}

export function recentVisits(id: string) {
    const oldest = today() - WINDOW_DAYS;
    let own = 0;
    for (const day in log[id]) if (Number(day) > oldest) own += log[id][day];

    const since = Date.now() - WINDOW_DAYS * DAY;
    const discord = FrecencyStore.frecencyWithoutFetchingLatest.usageHistory[id]?.recentUses.filter(t => t > since).length ?? 0;
    // Both saw the same visits, so not their sum
    return Math.max(own, discord);
}

/** How much a server or channel was visited lately. Logarithmic, so +1 means twice as much. */
export function visits(id?: string) {
    if (!id) return 0;
    try {
        // Lifetime use only breaks ties, mostly between places not visited lately
        return Math.log2(1 + recentVisits(id)) + Math.log2(1 + Math.max(0, FrecencyStore.getScoreWithoutFetchingLatest(id))) / 100;
    } catch {
        // Only the order depends on it, so a changed store must not break the window
        return 0;
    }
}

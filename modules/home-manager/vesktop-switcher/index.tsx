/*
 * frogix switcher: a Ctrl+K replacement that can stand in for Discord's
 * server and channel lists.
 *
 * Built into Vencord by modules/home-manager/vesktop.nix. It only reads
 * Discord's stores and never patches Discord's code, so a Discord update can
 * break this window but not the client.
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

import "./style.css";

import * as DataStore from "@api/DataStore";
import ErrorBoundary from "@components/ErrorBoundary";
import definePlugin from "@utils/types";
import { closeModal, GuildReadStateStore, openModal, SelectedGuildStore } from "@webpack/common";

import { recents, RECENTS_KEY } from "./items";
import { Switcher } from "./Switcher";

let modalKey: string | undefined;

function close() {
    if (modalKey) closeModal(modalKey);
    modalKey = undefined;
}

const SafeSwitcher = ErrorBoundary.wrap(Switcher);

function onKeyDown(e: KeyboardEvent) {
    if (e.key.toLowerCase() !== "k" || !(e.ctrlKey || e.metaKey) || e.shiftKey || e.altKey) return;
    // Runs in the capture phase on window, so Discord's own Ctrl+K never fires
    e.preventDefault();
    e.stopImmediatePropagation();
    if (modalKey) return close();
    modalKey = openModal(() => <SafeSwitcher onClose={close} />, { onCloseCallback: () => modalKey = undefined });
}

// For the theme: what the line at the top edge should show. An attribute on the
// root is far cheaper than the :has() selectors CSS alone would need.
function publishUnread() {
    const guildId = SelectedGuildStore.getGuildId();
    const state = GuildReadStateStore.getTotalMentionCount() > 0 ? "mentions"
        : guildId && GuildReadStateStore.hasUnread(guildId) ? "server"
            : "none";
    const { dataset } = document.documentElement;
    if (dataset.fswUnread !== state) dataset.fswUnread = state;
}

export default definePlugin({
    name: "FrogixSwitcher",
    description: "Replaces Ctrl+K with a switcher that lists unreads by server and browses channels by category",
    authors: [{ name: "frogix", id: 0n }],
    enabledByDefault: true,

    flux: {
        CHANNEL_SELECT({ channelId }: { channelId?: string | null; }) {
            publishUnread();
            if (!channelId) return;
            recents.splice(0, recents.length, channelId, ...recents.filter(id => id !== channelId).slice(0, 29));
            DataStore.set(RECENTS_KEY, [...recents]);
        }
    },

    async start() {
        window.addEventListener("keydown", onKeyDown, true);
        GuildReadStateStore.addChangeListener(publishUnread);
        publishUnread();
        const saved = await DataStore.get<string[]>(RECENTS_KEY) ?? [];
        recents.push(...saved.filter(id => !recents.includes(id)));
    },

    stop() {
        window.removeEventListener("keydown", onKeyDown, true);
        GuildReadStateStore.removeChangeListener(publishUnread);
        delete document.documentElement.dataset.fswUnread;
        close();
    }
});

/*
 * frogix switcher: a Ctrl+K replacement that can stand in for Discord's
 * server and channel lists.
 *
 * Built into Vencord by modules/home-manager/vesktop.nix. Ctrl+K only reads
 * Discord's stores. The home page and home button are two small patches to
 * Discord's code: if an update moves that code, Vencord skips them and Discord's
 * own friends page is back.
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

import "./style.css";

import * as DataStore from "@api/DataStore";
import ErrorBoundary from "@components/ErrorBoundary";
import definePlugin from "@utils/types";
import { closeModal, GuildReadStateStore, GuildStore, MessageStore, openModal, SelectedGuildStore, UserStore } from "@webpack/common";

import { Home, HomeButton } from "./Home";
import { startJoins, stopJoins } from "./joins";
import { recents, RECENTS_KEY } from "./items";
import { Switcher } from "./Switcher";
import { loadVisits, trackVisit } from "./visits";

let modalKey: string | undefined;
let closing = false;

// Same as the leave animation in style.css
const LEAVE_MS = 150;

/** Plays the leave animation, then removes the switcher */
function close() {
    if (!modalKey || closing) return;
    const key = modalKey;
    closing = true;
    document.querySelector(".vc-fsw-root:not(.vc-fsw-page)")?.classList.add("vc-fsw-leaving");
    setTimeout(() => {
        closing = false;
        closeModal(key);
        if (modalKey === key) modalKey = undefined;
    }, LEAVE_MS);
}

const SafeSwitcher = ErrorBoundary.wrap(Switcher);
const SafeHomeButton = ErrorBoundary.wrap(HomeButton, { noop: true });

function onKeyDown(e: KeyboardEvent) {
    const key = e.key.toLowerCase();
    if ((key !== "k" && key !== "t") || !(e.ctrlKey || e.metaKey) || e.shiftKey || e.altKey) return;
    // Runs in the capture phase on window, so Discord's own Ctrl+K / Ctrl+T never fires
    e.preventDefault();
    e.stopImmediatePropagation();
    if (key === "t") {
        const guildId = SelectedGuildStore.getGuildId();
        const guild = guildId ? GuildStore.getGuild(guildId) : undefined;
        if (!guild) return;
        if (modalKey) return close();
        modalKey = openModal(
            () => <SafeSwitcher onClose={close} initialScope={{ guildId: guild.id, name: guild.name }} />,
            { onCloseCallback: () => modalKey = undefined }
        );
        return;
    }
    if (modalKey) return close();
    // The home page already is the switcher
    const homeInput = document.querySelector<HTMLInputElement>(".vc-fsw-page .vc-fsw-input");
    if (homeInput) return homeInput.focus();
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

// ThemeAttributes' bundle patch can miss Discord's message wrapper. Use the
// same attributes on the bubble itself until upstream reliably supplies them.
const bubbleSelector = 'li[id^="chat-messages-"] > [class*="message_"]';

function labelBubble(bubble: HTMLElement) {
    const match = /^chat-messages-(\d+)-(\d+)$/.exec(bubble.parentElement?.id ?? "");
    if (!match) return;
    const author = MessageStore.getMessage(match[1], match[2])?.author?.id;
    if (!author) return;
    bubble.dataset.authorId = author;
    bubble.dataset.isSelf = String(author === UserStore.getCurrentUser()?.id);
}

function labelBubbles(root: Element) {
    if (root instanceof HTMLElement && root.matches(bubbleSelector)) labelBubble(root);
    root.querySelectorAll<HTMLElement>(bubbleSelector).forEach(labelBubble);
}

const bubbleObserver = new MutationObserver(records => {
    for (const record of records) {
        if (record.type === "attributes" && record.target instanceof HTMLLIElement)
            labelBubbles(record.target);
        for (const node of record.addedNodes)
            if (node instanceof Element) labelBubbles(node);
    }
});

export default definePlugin({
    name: "FrogixSwitcher",
    description: "Replaces Ctrl+K with a switcher that lists unreads by server and browses channels by category",
    authors: [{ name: "frogix", id: 0n }],
    dependencies: ["UserSettingsAPI"],
    enabledByDefault: true,

    patches: [
        {
            // Friends page: swap the type of its outer element, keep its props
            find: 'get("confirm-age")',
            replacement: {
                match: /"main"(?=,\{className:\i\.\i,"aria-label":\i\.intl\.string\(\i\.t#{intl::FRIENDS}\))/,
                replace: "$self.Home"
            }
        },
        {
            // Header above every channel: put the home button first
            find: ".HEADER_BAR)",
            replacement: {
                match: /(?<=hideSearch:.{0,900}?keepToastsBelow:\i,children:)\i(?=\}\)\}function)/,
                replace: "[$self.homeButton(),$&]"
            }
        }
    ],

    Home: ErrorBoundary.wrap(Home, { fallback: ({ wrappedProps }) => <main {...wrappedProps} /> }),
    homeButton: () => <SafeHomeButton key="vc-fsw-home" />,

    flux: {
        CHANNEL_SELECT({ guildId, channelId }: { guildId?: string | null; channelId?: string | null; }) {
            publishUnread();
            trackVisit(guildId, channelId);
            if (!channelId) return;
            recents.splice(0, recents.length, channelId, ...recents.filter(id => id !== channelId).slice(0, 29));
            DataStore.set(RECENTS_KEY, [...recents]);
        }
    },

    async start() {
        startJoins();
        bubbleObserver.observe(document.body, { childList: true, subtree: true, attributeFilter: ["id"] });
        labelBubbles(document.body);
        window.addEventListener("keydown", onKeyDown, true);
        GuildReadStateStore.addChangeListener(publishUnread);
        publishUnread();
        await loadVisits();
        const saved = await DataStore.get<string[]>(RECENTS_KEY) ?? [];
        recents.push(...saved.filter(id => !recents.includes(id)));
    },

    stop() {
        stopJoins();
        bubbleObserver.disconnect();
        window.removeEventListener("keydown", onKeyDown, true);
        GuildReadStateStore.removeChangeListener(publishUnread);
        delete document.documentElement.dataset.fswUnread;
        close();
    }
});

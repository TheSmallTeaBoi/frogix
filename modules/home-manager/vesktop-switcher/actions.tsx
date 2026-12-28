/* SPDX-License-Identifier: GPL-3.0-or-later */

import { getUserSettingLazy } from "@api/UserSettings";
import { classNameFactory } from "@utils/css";
import { findByPropsLazy } from "@webpack";
import { MediaEngineStore, React, SelectedChannelStore, SelfPresenceStore, SettingsRouter, useStateFromStores } from "@webpack/common";

import { Item } from "./items";

const cl = classNameFactory("vc-fsw-");

const AudioActions = findByPropsLazy("toggleSelfMute", "toggleSelfDeaf");
const VoiceActions = findByPropsLazy("selectVoiceChannel", "selectChannel");
const StatusSetting = getUserSettingLazy<string>("status", "status");

const STATUSES = ["online", "idle", "dnd", "invisible"] as const;
const STATUS_LABEL: Record<string, string> = {
    online: "Online",
    idle: "Idle",
    dnd: "Do Not Disturb",
    invisible: "Invisible"
};

export function cycleStatus(current: string) {
    const idx = STATUSES.indexOf(current as typeof STATUSES[number]);
    const next = STATUSES[(idx + 1) % STATUSES.length];
    StatusSetting?.updateSetting(next);
}

/** Compact user controls (status, mute, deafen, disconnect, settings) for both the home screen and Ctrl+K */
export function Controls({ onClose }: { onClose?(): void; }) {
    const muted = useStateFromStores([MediaEngineStore], () => MediaEngineStore.isSelfMute());
    const deafened = useStateFromStores([MediaEngineStore], () => MediaEngineStore.isSelfDeaf());
    const voiceId = useStateFromStores([SelectedChannelStore], () => SelectedChannelStore.getVoiceChannelId());
    const status = useStateFromStores([SelfPresenceStore], () => SelfPresenceStore.getStatus() ?? "online");

    return (
        <div className={cl("controls")} role="toolbar" aria-label="User controls">
            <button
                className={cl("ctrl")}
                title={`Status: ${STATUS_LABEL[status] ?? status} (click to cycle)`}
                aria-label={`Status: ${STATUS_LABEL[status] ?? status}`}
                tabIndex={-1}
                onClick={() => cycleStatus(status)}
            >
                <span className={cl("status-dot")} data-status={status} />
            </button>
            <button
                className={cl("ctrl", { active: muted })}
                title={muted ? "Unmute" : "Mute"}
                aria-label={muted ? "Unmute" : "Mute"}
                aria-pressed={muted}
                tabIndex={-1}
                onClick={() => AudioActions.toggleSelfMute?.()}
            >
                {muted ? (
                    <svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor" aria-hidden>
                        <path d="M12 2a3 3 0 0 0-3 3v4.2l5.9 5.9c.07-.35.1-.72.1-1.1V5a3 3 0 0 0-3-3ZM5.3 3.9a1 1 0 0 0-1.4 1.4l14.8 14.8a1 1 0 0 0 1.4-1.4l-2.3-2.3A7 7 0 0 0 19 12a1 1 0 1 0-2 0 5 5 0 0 1-.6 2.4l-1.5-1.5a3 3 0 0 1-5.8-1V11L5.3 3.9ZM6 11a1 1 0 0 0-1 1 7 7 0 0 0 6 6.9V21H9a1 1 0 1 0 0 2h6a1 1 0 1 0 0-2h-2v-2.1c1-.14 1.9-.5 2.7-1l-1.5-1.5A5 5 0 0 1 7 12a1 1 0 0 0-1-1Z" />
                    </svg>
                ) : (
                    <svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor" aria-hidden>
                        <path d="M12 2a3 3 0 0 0-3 3v7a3 3 0 0 0 6 0V5a3 3 0 0 0-3-3ZM6 11a1 1 0 0 0-1 1 7 7 0 0 0 6 6.9V21H9a1 1 0 1 0 0 2h6a1 1 0 1 0 0-2h-2v-2.1a7 7 0 0 0 6-6.9 1 1 0 1 0-2 0 5 5 0 0 1-10 0 1 1 0 0 0-1-1Z" />
                    </svg>
                )}
            </button>
            <button
                className={cl("ctrl", { active: deafened })}
                title={deafened ? "Undeafen" : "Deafen"}
                aria-label={deafened ? "Undeafen" : "Deafen"}
                aria-pressed={deafened}
                tabIndex={-1}
                onClick={() => AudioActions.toggleSelfDeaf?.()}
            >
                {deafened ? (
                    <svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor" aria-hidden>
                        <path d="M5.3 3.9a1 1 0 0 0-1.4 1.4l14.8 14.8a1 1 0 0 0 1.4-1.4L5.3 3.9ZM12 3a9 9 0 0 0-5.4 1.8l1.4 1.4A7 7 0 0 1 19 12v2h-2a2 2 0 0 0-1.6.8l3.1 3.1A2 2 0 0 0 21 16v-4a9 9 0 0 0-9-9ZM4.9 8.7A9 9 0 0 0 3 14v2a3 3 0 0 0 3 3h2a2 2 0 0 0 2-2v-3a2 2 0 0 0-2-2H5v-.7l-.1-2.6Z" />
                    </svg>
                ) : (
                    <svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor" aria-hidden>
                        <path d="M12 3a9 9 0 0 0-9 9v4a3 3 0 0 0 3 3h2a2 2 0 0 0 2-2v-3a2 2 0 0 0-2-2H5a7 7 0 0 1 14 0h-3a2 2 0 0 0-2 2v3a2 2 0 0 0 2 2h2a3 3 0 0 0 3-3v-4a9 9 0 0 0-9-9Z" />
                    </svg>
                )}
            </button>
            {voiceId && (
                <button
                    className={cl("ctrl", { active: true })}
                    title="Disconnect from voice"
                    aria-label="Disconnect from voice"
                    tabIndex={-1}
                    onClick={() => VoiceActions.selectVoiceChannel?.(null)}
                >
                    <svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor" aria-hidden>
                        <path d="M12 9c-1.6 0-3.15.25-4.6.72v3.1c0 .39-.23.74-.56.9-.98.49-1.87 1.12-2.66 1.85-.18.18-.43.28-.7.28-.28 0-.53-.11-.71-.29L.29 13.08a.996.996 0 0 1 0-1.41C3.39 8.77 7.49 7 12 7s8.61 1.77 11.71 4.67c.39.39.39 1.02 0 1.41l-2.48 2.48c-.18.18-.43.29-.71.29-.27 0-.52-.11-.7-.28a11.27 11.27 0 0 0-2.67-1.85.996.996 0 0 1-.56-.9v-3.1C15.15 9.25 13.6 9 12 9Z" />
                    </svg>
                </button>
            )}
            <button
                className={cl("ctrl")}
                title="User Settings"
                aria-label="User Settings"
                tabIndex={-1}
                onClick={() => {
                    onClose?.();
                    SettingsRouter.openUserSettings();
                }}
            >
                <svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor" aria-hidden>
                    <path d="M19.14 12.94c.04-.31.06-.63.06-.94s-.02-.63-.06-.94l2.03-1.58a.49.49 0 0 0 .12-.61l-1.92-3.32a.49.49 0 0 0-.59-.22l-2.39.96a7.03 7.03 0 0 0-1.62-.94l-.36-2.54a.48.48 0 0 0-.48-.41h-3.84a.48.48 0 0 0-.48.41l-.36 2.54c-.59.24-1.13.57-1.62.94l-2.39-.96a.49.49 0 0 0-.59.22L2.74 8.87a.48.48 0 0 0 .12.61l2.03 1.58c-.04.31-.06.63-.06.94s.02.63.06.94l-2.03 1.58a.49.49 0 0 0-.12.61l1.92 3.32c.12.22.37.29.59.22l2.39-.96c.5.38 1.03.7 1.62.94l.36 2.54c.05.24.24.41.48.41h3.84c.24 0 .44-.17.48-.41l.36-2.54c.59-.24 1.13-.56 1.62-.94l2.39.96c.22.08.47 0 .59-.22l1.92-3.32a.49.49 0 0 0-.12-.61l-2.01-1.58ZM12 15.6A3.6 3.6 0 1 1 12 8.4a3.6 3.6 0 0 1 0 7.2Z" />
                </svg>
            </button>
        </div>
    );
}

/** Searchable command items so settings, mute, deafen, voice disconnect and status are also reachable from the keyboard */
export function actionItems(openFriends?: () => void): Item[] {
    const muted = MediaEngineStore.isSelfMute();
    const deafened = MediaEngineStore.isSelfDeaf();
    const voiceId = SelectedChannelStore.getVoiceChannelId();

    const make = (key: string, name: string, aliases: string, run: () => void): Item => ({
        key: `action-${key}`,
        kind: "action",
        name,
        aliases,
        guildName: "Action",
        category: "",
        unread: false,
        unreadRaw: false,
        mentions: 0,
        run
    });

    const list: Item[] = [
        make("settings", "User Settings", "preferences config account appearance voice audio", () => SettingsRouter.openUserSettings()),
        make("mute", muted ? "Unmute Microphone" : "Mute Microphone", "mic audio voice mute unmute", () => AudioActions.toggleSelfMute?.()),
        make("deafen", deafened ? "Undeafen Audio" : "Deafen Audio", "headphones sound audio deafen undeafen", () => AudioActions.toggleSelfDeaf?.()),
        make("status-online", "Set Status: Online", "presence green available", () => StatusSetting?.updateSetting("online")),
        make("status-idle", "Set Status: Idle", "presence away yellow", () => StatusSetting?.updateSetting("idle")),
        make("status-dnd", "Set Status: Do Not Disturb", "presence dnd busy red", () => StatusSetting?.updateSetting("dnd")),
        make("status-invisible", "Set Status: Invisible", "presence offline hidden ghost", () => StatusSetting?.updateSetting("invisible"))
    ];

    if (voiceId) {
        list.splice(3, 0, make("disconnect", "Disconnect Voice", "leave call hangup vc", () => VoiceActions.selectVoiceChannel?.(null)));
    }
    if (openFriends) {
        list.push(make("friends", "Friends", "requests pending contacts", openFriends));
    }
    return list;
}

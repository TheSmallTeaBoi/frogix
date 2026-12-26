/* SPDX-License-Identifier: GPL-3.0-or-later */

import { NavigationRouter, RelationshipStore, useEffect, useLayoutEffect, useState, useStateFromStores } from "@webpack/common";
import { ComponentPropsWithoutRef } from "react";

import { Switcher } from "./Switcher";

// Set while Discord's home page is on screen
let showSwitcher: (() => void) | undefined;

export function goHome() {
    NavigationRouter.transitionTo("/channels/@me");
    // Already there with the friends list open: the route does not change
    showSwitcher?.();
}

export function HomeButton() {
    return (
        <button className="vc-fsw-home" aria-label="Home" title="Home" onClick={goHome}>
            <svg width="20" height="20" viewBox="0 0 24 24" fill="currentColor" aria-hidden>
                <path d="M11.3 2.6a1 1 0 0 1 1.4 0l9 8.5a1 1 0 0 1-.7 1.7h-1V20a1.5 1.5 0 0 1-1.5 1.5H15V15.5a1 1 0 0 0-1-1h-4a1 1 0 0 0-1 1v6H5.5A1.5 1.5 0 0 1 4 20v-7.2H3a1 1 0 0 1-.7-1.7z" />
            </svg>
        </button>
    );
}

/** Takes the place of the friends page's <main>, whose props it gets */
export function Home(props: ComponentPropsWithoutRef<"main">) {
    const [friends, setFriends] = useState(false);
    const requests = useStateFromStores([RelationshipStore], () => RelationshipStore.getPendingCount());

    useEffect(() => {
        showSwitcher = () => setFriends(false);
        return () => showSwitcher = undefined;
    }, []);

    // style.css hides the sidebar while this is set
    useLayoutEffect(() => {
        if (friends) return;
        document.documentElement.dataset.fswHome = "";
        return () => { delete document.documentElement.dataset.fswHome; };
    }, [friends]);

    if (friends) return <main {...props} />;
    return (
        <main className={props.className} aria-label="Home">
            <Switcher page={{ requests, openFriends: () => setFriends(true) }} />
        </main>
    );
}

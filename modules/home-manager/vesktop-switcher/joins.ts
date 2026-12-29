// Lets the theme round the step between two bubbles of one run. CSS cannot
// measure a neighbour, so this hands each bubble its width minus the one above
// (--vt-above) and below (--vt-below); vesktop-vitrina.css draws from those.

const ROWS = 'li[class*="messageListItem_"] > [class*="message_"][class*="compact_"]';

let mutations: MutationObserver | undefined;
let resizes: ResizeObserver | undefined;
let frame = 0;

function set(row: HTMLElement, name: string, value: number | undefined) {
    if (value === undefined) row.style.removeProperty(name);
    else row.style.setProperty(name, `${value}px`);
}

function shape() {
    frame = 0;
    const rows = Array.from(document.querySelectorAll<HTMLElement>(ROWS));
    // Read every width before writing anything, to lay the page out once.
    // The computed width, not the on-screen rect: a bubble still popping in is
    // scaled, and whole pixels would leave hairlines at the joins.
    const widths = rows.map(row => parseFloat(getComputedStyle(row).width));
    // A follow-up joins the row right above it, not across a date or "new" divider.
    const joined = rows.map((row, i) =>
        i > 0
        && !row.matches('[class*="groupStart_"]')
        && row.parentElement?.previousElementSibling === rows[i - 1].parentElement);

    rows.forEach((row, i) => {
        resizes?.observe(row);
        set(row, "--vt-above", joined[i] ? widths[i] - widths[i - 1] : undefined);
        set(row, "--vt-below", joined[i + 1] ? widths[i] - widths[i + 1] : undefined);
    });
}

function schedule() {
    frame ||= requestAnimationFrame(shape);
}

export function startJoins() {
    mutations = new MutationObserver(schedule);
    resizes = new ResizeObserver(schedule);
    mutations.observe(document.body, { childList: true, subtree: true });
    schedule();
}

export function stopJoins() {
    mutations?.disconnect();
    resizes?.disconnect();
    cancelAnimationFrame(frame);
    frame = 0;
    for (const row of document.querySelectorAll<HTMLElement>(ROWS)) {
        set(row, "--vt-above", undefined);
        set(row, "--vt-below", undefined);
    }
}

// The glyph for a workspace from what is on it, by the rules of
// frogix.vitrina.workspaceIcons: [{ icon, apps }], first match wins.
.pragma library

// for a workspace with windows on it that no rule names
const other = "\uf2d0"

// an app id, where * stands for anything, or "title:text"
function matcher(pattern) {
    if (pattern.startsWith("title:")) {
        const text = pattern.slice(6).toLowerCase()
        return window => window.title.toLowerCase().includes(text)
    }
    const exact = pattern.split("*").map(part => part.replace(/[.+?^${}()|[\]\\]/g, "\\$&")).join(".*")
    const regex = new RegExp("^" + exact + "$", "i")
    return window => regex.test(window.app)
}

function compile(rules) {
    return rules.map(rule => ({ icon: rule.icon, matches: rule.apps.map(matcher) }))
}

// windows: [{ app, title }]
function glyph(windows, rules) {
    if (windows.length === 0)
        return ""
    const found = rules.find(rule => rule.matches.some(match => windows.some(match)))
    return found ? found.icon : other
}

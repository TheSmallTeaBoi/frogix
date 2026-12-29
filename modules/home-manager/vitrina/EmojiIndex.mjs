// Build the searchable catalog off the UI thread as soon as the file loads.
WorkerScript.onMessage = function (text) {
    const rows = []
    for (const line of text.split("\n")) {
        const parts = line.split("\t")
        if (parts.length < 2)
            continue
        const [char, category, subcategory, name = "", keywords = ""] = parts
        rows.push({
            order: rows.length,
            name: name.toLowerCase(),
            haystack: [category, subcategory, name, keywords].join(" ").toLowerCase(),
            item: { kind: "emoji", char: char, title: name, subtitle: category, icon: "", copyText: char }
        })
    }
    // Variants of the same emoji share a title. Keep the dataset's order.
    rows.sort((a, b) => a.item.title.localeCompare(b.item.title) || a.order - b.order)
    WorkerScript.sendMessage(rows)
}

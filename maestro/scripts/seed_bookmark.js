// Creates a bookmark with a known article under this run's label and waits until
// the server has processed it. The HTML is sent along, so the server fetches nothing.
//
// TITLE         bookmark title, also the article's heading
// KEY           output name, "bookmark" by default: ${output.bookmark}
// EXTRA_LABEL   second label, for flows that need a list of their own
// READ_PROGRESS, IS_ARCHIVED, IS_MARKED   initial state
const has = (name) => typeof globalThis[name] !== 'undefined' && globalThis[name] !== ''
const key = has('KEY') ? KEY : 'bookmark'
const headers = {
    Authorization: 'Bearer ' + E2E_ACCESS_TOKEN,
    'Content-Type': 'application/json',
}

function call(method, path, body) {
    const response = http.request(E2E_ENDPOINT + '/api' + path, {
        method,
        headers,
        body: body ? JSON.stringify(body) : undefined,
    })
    if (!response.ok) {
        throw new Error(method + ' ' + path + ' failed with ' + response.status)
    }
    return response
}

const paragraph =
    'This article exists only while the end to end tests run. It has enough text to scroll, ' +
    'to be read aloud and to be highlighted, and it is deleted when the run is over.'
const paragraphs = Array.from({ length: 40 }, (_, i) => '<p>Paragraph ' + (i + 1) + '. ' + paragraph + '</p>')
const html =
    '<html lang="en"><head><title>' + TITLE + '</title></head><body><article>' +
    '<h1>' + TITLE + '</h1><p>Highlightable opening words of the article.</p>' +
    '<p><a href="https://example.com/">Link to example.com</a></p>' +
    paragraphs.join('') + '</article></body></html>'

const labels = [E2E_LABEL]
if (has('EXTRA_LABEL')) labels.push(EXTRA_LABEL)

const startedAt = Date.now()
const created = call('POST', '/bookmarks', {
    url: 'https://example.com/' + E2E_LABEL + '/' + key,
    title: TITLE,
    labels,
    html,
})
const idHeader = Object.keys(created.headers).find((name) => name.toLowerCase() === 'bookmark-id')
const id = String(created.headers[idHeader])

// Creation is async. There is no sleep here, the request itself is the pause.
let bookmark = null
for (let attempt = 0; attempt < 200; attempt++) {
    const response = http.get(E2E_ENDPOINT + '/api/bookmarks/' + id, { headers })
    if (response.ok) {
        bookmark = json(response.body)
        if (bookmark.loaded) break
    }
}
if (!bookmark || !bookmark.loaded) throw new Error('Bookmark ' + id + ' was never processed')

const state = {}
if (has('READ_PROGRESS')) state.read_progress = Number(READ_PROGRESS)
if (has('IS_ARCHIVED')) state.is_archived = IS_ARCHIVED === 'true'
if (has('IS_MARKED')) state.is_marked = IS_MARKED === 'true'
if (Object.keys(state).length > 0) call('PATCH', '/bookmarks/' + id, state)

// The server sorts by full seconds. Without a gap the order of the list is random.
while (Date.now() - startedAt < 1100) {}

output[key] = id

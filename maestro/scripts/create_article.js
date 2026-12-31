// Saves an article without an image and with PARAGRAPHS paragraphs: ${output.articleId}
const paragraph = '<p>' + 'Plain text that is long enough to wrap on every screen. '.repeat(6) + '</p>'
const headers = { Authorization: 'Bearer ' + E2E_ACCESS_TOKEN, 'Content-Type': 'application/json' }
const created = http.post(E2E_ENDPOINT + '/api/bookmarks', {
    headers: headers,
    body: JSON.stringify({
        url: 'https://example.com/' + E2E_LABEL + '/progress/' + PARAGRAPHS,
        title: 'Progress on open',
        labels: [E2E_LABEL],
        html: '<html><head><title>Progress on open</title></head><body><article><h1>Progress on open</h1>' + paragraph.repeat(Number(PARAGRAPHS)) + '</article></body></html>',
    }),
})
if (!created.ok) throw new Error('Saving the article failed with ' + created.status)
const idHeader = Object.keys(created.headers).find((name) => name.toLowerCase() === 'bookmark-id')
output.articleId = String(created.headers[idHeader])

// There is no sleep here, the requests themselves are the pause.
const startedAt = Date.now()
let ready = false
while (!ready && Date.now() - startedAt < 20000) {
    ready = json(http.get(E2E_ENDPOINT + '/api/bookmarks/' + output.articleId, { headers: headers }).body).has_article
}
if (!ready) throw new Error('The server did not finish the article')

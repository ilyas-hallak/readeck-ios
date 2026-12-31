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

let ready = false
for (let attempt = 0; attempt < 100 && !ready; attempt++) {
    ready = json(http.get(E2E_ENDPOINT + '/api/bookmarks/' + output.articleId, { headers: headers }).body).has_article
}
if (!ready) throw new Error('The server did not finish the article')

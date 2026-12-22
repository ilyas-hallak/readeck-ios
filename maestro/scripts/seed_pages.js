// Creates one bookmark more than fits on a page under the label LABEL, archived
// and dated back so they stay out of the way of the other flows. Bookmark number 1
// is the oldest, so it ends up on the second page.
const headers = {
    Authorization: 'Bearer ' + E2E_ACCESS_TOKEN,
    'Content-Type': 'application/json',
}
const pageSize = 50

function call(method, path, body) {
    const response = http.request(E2E_ENDPOINT + '/api' + path, { method, headers, body: JSON.stringify(body) })
    if (!response.ok) throw new Error(method + ' ' + path + ' failed with ' + response.status)
    return response
}

for (let number = 1; number <= pageSize + 1; number++) {
    const title = 'E2E page entry ' + number
    const created = call('POST', '/bookmarks', {
        url: 'https://example.com/' + E2E_LABEL + '/page/' + number,
        title,
        labels: [E2E_LABEL, LABEL],
        created: new Date(Date.UTC(2020, 0, 1, 0, number)).toISOString(),
        html: '<html><head><title>' + title + '</title></head><body><article><p>' + title + '</p></article></body></html>',
    })
    const idHeader = Object.keys(created.headers).find((name) => name.toLowerCase() === 'bookmark-id')
    const id = String(created.headers[idHeader])
    call('PATCH', '/bookmarks/' + id, { is_archived: true })
    if (number === 1) output.oldest = id
}

// Counts the bookmarks of this run whose URL contains URL_PART: ${output.linkCount}
const response = http.get(E2E_ENDPOINT + '/api/bookmarks?limit=100&labels=' + encodeURIComponent('"' + E2E_LABEL + '"'), {
    headers: { Authorization: 'Bearer ' + E2E_ACCESS_TOKEN },
})
if (!response.ok) throw new Error('Loading the bookmarks failed with ' + response.status)
output.linkCount = json(response.body).filter((bookmark) => bookmark.url.includes(URL_PART)).length

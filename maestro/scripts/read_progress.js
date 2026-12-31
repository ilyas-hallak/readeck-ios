// The reading progress the server has for BOOKMARK_ID: ${output.readProgress}
const response = http.get(E2E_ENDPOINT + '/api/bookmarks/' + BOOKMARK_ID, {
    headers: { Authorization: 'Bearer ' + E2E_ACCESS_TOKEN },
})
if (!response.ok) throw new Error('Loading the bookmark failed with ' + response.status)
output.readProgress = json(response.body).read_progress

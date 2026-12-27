# Pilah 2.0

A local Mac app for reviewing exact duplicates. Open Pilah in your Applications folder. No account, service or network connection is required.

## First review

1. Read the scope at the top. **Edit** lets you change the source folders and protected reference folders. **Quick scan** requires at least one loose copy. **Deep scan** also compares reference files with each other.
2. Start with **In other folders**. Only direct files in a source folder count as loose. By default the sources are Downloads and Desktop. Subfolders and Documents, Pictures, Movies and Music are protected references. A match only establishes identical file contents. Neither filename nor date identifies an original.
3. Search all names and paths. **Newest** uses the latest modification in a group. Select a row and use the arrow keys to navigate, Space to preview, and Escape to close the preview. Click the eye on a specific copy to inspect that file. Use Finder or Copy path when a preview is unavailable.
4. Choose **Keep all** to finish that group, **Skip** to put it in **Later**, or check the exact copies you want and click **Add to cleanup**. This only queues a decision. A bulk selection link appears when every eligible loose copy in the group can be selected while keeping a safe independent copy.
5. **Pending only** hides decided and skipped groups. Progress counts kept, previously reviewed and queued groups. **Undo decision** reverses the last decision. A kept group can be reopened in **Reviewed**. Old review marks appear as **Previously reviewed**. None authorizes a file move.
6. Add groups to the queue, then choose **Review selection**. Inspect every selected and remaining path, including the verified keeper. Use **Remove** to exclude a file. **Back to review** keeps the queue. Only **Move to Trash…** followed by the explicit **Move to Trash** confirmation moves files. Cancel leaves them in place.
7. Check the result. **Show in Trash** reveals an item and **Put back** tries to restore that exact file without replacing another. **Last cleanup** is available until another cleanup or quit. If a restore is blocked, check Trash in Finder. Pilah never empties Trash.

## What the numbers mean

- Repeated data counts one file size for each independent copy beyond one. This includes protected references. Under Scan details, the eligible estimate reserves a survivor and excludes protected copies. The queue total counts just selected files. A rounded per-file value can differ from a rounded total.
- Trash uses storage. APFS clones and compression can reduce actual savings. No figure promises immediately freed space.
- Large means at least 100 MB. The 90-day category checks creation and modification dates. It cannot establish whether a file is still in use.

## Safety and privacy

- Exact matching checks size, SHA-256 and every data byte. Different edits and visually similar photos are excluded. Tags, dates, permissions, extended attributes and other metadata can differ. The review sheet flags common differences. Inspect important originals before moving anything.
- An incomplete scan pauses cleanup. Open View details to see up to 20 affected paths and reasons, check permissions or adjust the scope, then retry. Hidden files, empty files, aliases, symlinks, Photos libraries, selected development folders, credentials, nested volumes and cloud placeholders may be skipped.
- Cleanup is limited to eligible loose files on the home volume. Pilah protects references, hard links, detected synchronized locations, restricted files, resource forks and the last verified copy. A custom sync location may lack recognizable markers. Keep such locations in the reference list.
- Pilah checks the batch for changed files before starting, then rechecks identity and exact contents against a surviving copy before each move. A failure stops the batch. Earlier successful moves are shown in the results. There is no permanent deletion fallback.
- Scan settings, category positions, search terms and review markers stay in local app preferences. Group decisions use a fingerprint of paths, roles and contents. When those change, review the new group. Selections stay in memory and clear on rescan or quit. No automatic cleanup runs on launch.

## Development

Build with ./build.sh on macOS 14 or later with Command Line Tools. The app in .build is signed locally for this Mac. It is not notarized for distribution.

Run ./test.sh to check synthetic files, the review model, native views, large in-memory lists and video playback if ffmpeg is installed. Run ./test.sh --native-trash to also send one freshly generated test file to macOS Trash and restore it. The native Trash check never empties Trash. Tests/FixtureApp.swift hosts a separate dummy-only window for manual checks. Tests never use the real scan folders unless the separate scanner measurement mode is explicitly requested.

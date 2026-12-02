#!/bin/zsh
set -euo pipefail
project_dir="${0:A:h:h}"
cd "$project_dir"
mkdir -p .build
swiftc -swift-version 5 -parse-as-library Sources/Gallery/GalleryPreferences.swift Sources/Gallery/GalleryRelease.swift Sources/Gallery/GalleryUpdateController.swift Tests/UpdateTests/UpdateTests.swift -o .build/gallery-update-tests
.build/gallery-update-tests
swiftc -swift-version 5 -parse-as-library Sources/Gallery/Models.swift Sources/Gallery/DeletedArchive.swift Tests/GalleryTests/GalleryTests.swift -o .build/gallery-model-tests
.build/gallery-model-tests
swiftc -swift-version 5 -parse-as-library Sources/Gallery/Models.swift Sources/Gallery/DeletedArchive.swift Sources/Gallery/GridInteraction.swift Tests/GridScrollTests/GridScrollTests.swift -o .build/gallery-scroll-tests
.build/gallery-scroll-tests
swiftc -swift-version 5 -parse-as-library Sources/Gallery/FolderWatcher.swift Tests/FolderWatcherTests/FolderWatcherTests.swift -o .build/gallery-watcher-tests
.build/gallery-watcher-tests
swiftc -O -assert-config Debug -swift-version 5 -parse-as-library Sources/Gallery/Models.swift Sources/Gallery/DeletedArchive.swift Sources/Gallery/FolderWatcher.swift Sources/Gallery/Deletion.swift Sources/Gallery/GalleryPreferences.swift Sources/Gallery/VideoPlayback.swift Sources/Gallery/VideoCompatibility.swift Sources/Gallery/Thumbnails.swift Sources/Gallery/PhotosService.swift Sources/Gallery/FolderCatalog.swift Sources/Gallery/MetadataUndoHistory.swift Sources/Gallery/GalleryStore.swift Tests/PerformanceTests/PerformanceTests.swift -o .build/gallery-performance-tests
performance_root=$(mktemp -d "${TMPDIR:-/tmp/}gallery-performance.XXXXXX")
trap 'rm -rf -- "$performance_root"' EXIT
.build/gallery-performance-tests --library "$performance_root"

swiftc -swift-version 5 -parse-as-library Sources/Gallery/Models.swift Sources/Gallery/DeletedArchive.swift Sources/Gallery/FolderCatalog.swift Tests/FolderCatalogTests/FolderCatalogTests.swift -o .build/gallery-folder-catalog-tests
.build/gallery-folder-catalog-tests

swiftc -swift-version 5 -parse-as-library Sources/Gallery/GalleryPreferences.swift Sources/Gallery/VideoPlayback.swift Sources/Gallery/VideoCompatibility.swift Tests/VideoPlaybackTests/VideoPlaybackTests.swift -o .build/gallery-playback-tests
.build/gallery-playback-tests

swiftc -swift-version 5 -parse-as-library Sources/Gallery/Models.swift Sources/Gallery/DeletedArchive.swift Sources/Gallery/GalleryPreferences.swift Sources/Gallery/PreviewPresentation.swift Tests/PreviewPresentationTests/PreviewPresentationTests.swift -o .build/gallery-preview-tests
.build/gallery-preview-tests

swiftc -swift-version 5 -parse-as-library Sources/Gallery/Models.swift Sources/Gallery/DeletedArchive.swift Sources/Gallery/FolderWatcher.swift Sources/Gallery/Deletion.swift Sources/Gallery/GalleryPreferences.swift Sources/Gallery/VideoPlayback.swift Sources/Gallery/VideoCompatibility.swift Sources/Gallery/Thumbnails.swift Sources/Gallery/PhotosService.swift Sources/Gallery/FolderCatalog.swift Sources/Gallery/MetadataUndoHistory.swift Sources/Gallery/GalleryStore.swift Tests/MetadataUndoTests/MetadataUndoTests.swift -o .build/gallery-metadata-undo-tests
undo_root=$(mktemp -d "${TMPDIR:-/tmp/}gallery-metadata-undo.XXXXXX")
trap 'rm -rf -- "$performance_root" "$undo_root"' EXIT
.build/gallery-metadata-undo-tests --library "$undo_root"

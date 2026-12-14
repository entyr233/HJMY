import Foundation

enum ReaderBookmarkController {
    static func makeEntry(
        bookID: String,
        bookTitle: String,
        chapterURL: String,
        chapterTitle: String,
        pageIndex: Int,
        textOffset: Int? = nil
    ) -> BookmarkEntry {
        BookmarkEntry(
            bookID: bookID,
            bookTitle: bookTitle,
            chapterURL: chapterURL,
            chapterTitle: chapterTitle,
            pageIndex: max(pageIndex, 0),
            textOffset: textOffset.map { max($0, 0) },
            createdAt: Date(),
            updatedAt: Date()
        )
    }
}

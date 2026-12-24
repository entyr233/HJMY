import Foundation
import XCTest
@testable import mtsk

final class ICloudBackupStoreTests: XCTestCase {
    func testUploadCompletesWhenAllPayloadsUploadedEvenIfDirectoryFlagIsFalse() {
        let dataPackage = "mtsk-data-1234.mtskicloud"
        XCTAssertTrue(
            ICloudBackupStore.isUploadComplete(
                directoryUploaded: false,
                packageName: dataPackage,
                uploadedFiles: ["snapshot.json", "data.mtskbackup"],
                inspectedLocalFileCount: 2
            )
        )

        let booksPackage = "mtsk-books-5678.mtskicloud"
        XCTAssertTrue(
            ICloudBackupStore.isUploadComplete(
                directoryUploaded: false,
                packageName: booksPackage,
                uploadedFiles: ["snapshot.json", "data.mtskbackup", "localbooks.zip"],
                inspectedLocalFileCount: 3
            )
        )
    }

    func testUploadRemainsPendingWhileAnyLocalPayloadHasNotUploaded() {
        let booksPackage = "mtsk-books-5678.mtskicloud"
        // 即使目录本身已上报 uploaded，但载荷文件尚未全部传完，也不能误判为已上传。
        XCTAssertFalse(
            ICloudBackupStore.isUploadComplete(
                directoryUploaded: true,
                packageName: booksPackage,
                uploadedFiles: ["snapshot.json", "data.mtskbackup"],
                inspectedLocalFileCount: 3
            )
        )

        // 存在任何上传错误时必须返回 false。
        XCTAssertFalse(
            ICloudBackupStore.isUploadComplete(
                directoryUploaded: true,
                packageName: "mtsk-data-1234.mtskicloud",
                uploadedFiles: ["snapshot.json", "data.mtskbackup"],
                inspectedLocalFileCount: 2,
                uploadError: "iCloud 空间不足"
            )
        )
    }

    func testUnmaterializedRemoteBackupRecognizedAsUploadedAcrossDevices() {
        let booksPackage = "mtsk-books-remote.mtskicloud"
        XCTAssertTrue(
            ICloudBackupStore.isUploadComplete(
                directoryUploaded: false,
                directoryIsRemotePlaceholder: true,
                packageName: booksPackage,
                uploadedFiles: [],
                inspectedLocalFileCount: 0
            )
        )

        XCTAssertTrue(
            ICloudBackupStore.isUploadComplete(
                directoryUploaded: true,
                directoryIsRemotePlaceholder: false,
                packageName: booksPackage,
                uploadedFiles: [],
                inspectedLocalFileCount: 0
            )
        )

        // 本机无任何文件且目录既未上传也非云端占位时，保持等待上传。
        XCTAssertFalse(
            ICloudBackupStore.isUploadComplete(
                directoryUploaded: false,
                directoryIsRemotePlaceholder: false,
                packageName: booksPackage,
                uploadedFiles: [],
                inspectedLocalFileCount: 0
            )
        )
    }
}

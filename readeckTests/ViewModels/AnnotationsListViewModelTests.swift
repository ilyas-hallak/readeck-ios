import Testing
import Foundation
@testable import readeck

@Suite("AnnotationsListViewModel Tests")
@MainActor
struct AnnotationsListViewModelTests {

    private func createSUT() -> (AnnotationsListViewModel, TestUseCaseFactory) {
        let factory = TestUseCaseFactory()
        let vm = AnnotationsListViewModel(factory)
        return (vm, factory)
    }

    @Test("A successful delete notifies the callback with the annotation ID")
    func deleteSuccessNotifiesCallback() async {
        let (vm, factory) = createSUT()
        factory.mockDeleteAnnotation.result = .success(())
        var notifiedId: String?
        vm.onAnnotationDeleted = { notifiedId = $0 }

        await vm.deleteAnnotation(bookmarkId: "456", annotationId: "annotation-1")

        #expect(notifiedId == "annotation-1")
        #expect(vm.errorMessage == nil)
    }

    @Test("A failed delete does not notify the callback")
    func deleteFailureDoesNotNotifyCallback() async {
        let (vm, factory) = createSUT()
        factory.mockDeleteAnnotation.result = .failure(TestError.networkError)
        var callbackInvoked = false
        vm.onAnnotationDeleted = { _ in callbackInvoked = true }

        await vm.deleteAnnotation(bookmarkId: "456", annotationId: "annotation-1")

        #expect(callbackInvoked == false)
        #expect(vm.errorMessage != nil)
    }

    @Test("A highlight with a note is only deleted once the user confirmed")
    func deletionOfNoteNeedsConfirmation() async {
        let (vm, factory) = createSUT()
        let annotation = Annotation.stub(note: "Check")
        vm.annotations = [annotation]

        await vm.requestDeletion(of: annotation, bookmarkId: "456")

        #expect(vm.annotationToConfirm == annotation)
        #expect(vm.annotations == [annotation])
        #expect(factory.mockDeleteAnnotation.deletedAnnotationIds.isEmpty)
    }

    @Test("A highlight without a note is deleted right away")
    func deletionWithoutNote() async {
        let (vm, factory) = createSUT()
        vm.annotations = [.stub()]

        await vm.requestDeletion(of: .stub(), bookmarkId: "456")

        #expect(vm.annotationToConfirm == nil)
        #expect(factory.mockDeleteAnnotation.deletedAnnotationIds == ["a"])
    }

    @Test("A changed highlight updates the list and is passed on to the reader")
    func changedAnnotation() {
        let (vm, _) = createSUT()
        vm.annotations = [.stub(id: "a"), .stub(id: "b")]
        var passedOn: Annotation?
        vm.onAnnotationChanged = { passedOn = $0 }
        let changed = Annotation.stub(id: "b", color: "blue", note: "Check")

        vm.annotationWasChanged(changed)

        #expect(vm.annotations == [.stub(id: "a"), changed])
        #expect(passedOn == changed)
    }
}

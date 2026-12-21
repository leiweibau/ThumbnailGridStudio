import SwiftUI

struct PreviewPane: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(.quaternary)

                    if let item = viewModel.selectedVideo {
                        VideoPreview(viewModel: viewModel, item: item)
                            .id(item.id)
                    } else {
                        Image(nsImage: viewModel.previewImage(for: nil))
                            .resizable()
                            .scaledToFit()
                            .padding(14)
                    }
                }
            }
            .padding(24)
        }
    }
}

private struct VideoPreview: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var item: VideoItem

    private struct Request: Equatable {
        let revision: Int
        let rendering: Bool
    }

    var body: some View {
        Group {
            if case .generating = item.status {
                ProgressView(AppStrings.generatingPreview)
            } else if item.manualGrid != nil && item.previewImage == nil {
                if case .failed(let message) = item.status {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .padding()
                } else {
                    ProgressView(AppStrings.generatingPreview)
                }
            } else {
                Image(nsImage: viewModel.previewImage(for: item))
                    .resizable()
                    .scaledToFit()
                    .padding(14)
            }
        }
        .frame(minHeight: 140)
        .task(id: Request(revision: item.previewRevision, rendering: viewModel.isRendering)) {
            await viewModel.prepareManualPreview(for: item)
        }
    }
}

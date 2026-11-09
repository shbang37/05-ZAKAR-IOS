import SwiftUI
import Photos

struct AlbumsView: View {
    @State private var albums: [PHAssetCollection] = []
    @State private var smartAlbums: [PHAssetCollection] = []
    @State private var isAuthorized = false

    var body: some View {
        NavigationView {
            ZStack {
                PremiumBackground(style: .cool)
                
                ScrollView {
                    VStack(spacing: 24) {
                        // 내 앨범 섹션
                        if !albums.isEmpty {
                            albumSection(title: "내 앨범", collections: albums, icon: "folder.fill", iconColor: AppTheme.accent)
                                .padding(.top, 8)
                        }
                        
                        // 스마트 앨범 섹션 (골드는 강조 하나만 — 보조 색으로 구분)
                        if !smartAlbums.isEmpty {
                            albumSection(title: "스마트 앨범", collections: smartAlbums, icon: "folder", iconColor: AppTheme.textSecondary)
                        }
                        
                        Spacer(minLength: 20)
                    }
                    .padding(.vertical, 16)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("앨범")
                        .font(AppTheme.Typography.headline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
            }
        }
        .onAppear { requestAndFetch() }
    }
    
    /// 섹션 제목 + 한 장의 카드 안에 앨범마다 한 줄 (홈 메뉴 카드와 같은 구성)
    private func albumSection(title: String, collections: [PHAssetCollection], icon: String, iconColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(AppTheme.Typography.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .padding(.horizontal, 20)
            
            VStack(spacing: 0) {
                ForEach(Array(collections.enumerated()), id: \.element.localIdentifier) { index, collection in
                    if index > 0 {
                        Rectangle()
                            .fill(AppTheme.hairline)
                            .frame(height: 1)
                            .padding(.leading, 56)
                    }
                    NavigationLink(destination: AlbumDetailView(collection: collection)) {
                        albumCard(
                            icon: icon,
                            title: collection.localizedTitle ?? "앨범",
                            gradient: iconColor,
                            count: getAssetCount(for: collection)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(GlassCard(cornerRadius: AppTheme.Radius.card))
            .padding(.horizontal, 16)
        }
    }
    
    private func albumCard(icon: String, title: String, gradient: Color, count: Int) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(gradient)
                .frame(width: 28)
            
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AppTheme.Typography.headline)
                    .foregroundStyle(AppTheme.textPrimary)
                Text("\(count)개 항목")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            
            Spacer()
            
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.textTertiary)
        }
        .padding(16)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
    
    private func getAssetCount(for collection: PHAssetCollection) -> Int {
        let options = PHFetchOptions()
        let fetch = PHAsset.fetchAssets(in: collection, options: options)
        return fetch.count
    }

    private func requestAndFetch() {
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
            DispatchQueue.main.async {
                isAuthorized = (status == .authorized || status == .limited)
                guard isAuthorized else { return }
                fetchAlbums()
            }
        }
    }

    private func fetchAlbums() {
        var result: [PHAssetCollection] = []
        let userAlbums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        userAlbums.enumerateObjects { collection, _, _ in result.append(collection) }
        self.albums = result

        var smart: [PHAssetCollection] = []
        let smartFetch = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .any, options: nil)
        smartFetch.enumerateObjects { collection, _, _ in
            switch collection.assetCollectionSubtype {
            case .smartAlbumUserLibrary, // Recents
                 .smartAlbumFavorites,
                 .smartAlbumVideos,
                 .smartAlbumLivePhotos:
                smart.append(collection)
            default:
                break
            }
        }
        self.smartAlbums = smart
    }
}

struct AlbumDetailView: View {
    let collection: PHAssetCollection
    @State private var assets: [PHAsset] = []
    @EnvironmentObject var photoManager: PhotoManager
    @State private var isCleanModeActive = false
    @State private var selectedPhotoIndex = 0

    private let grid = [GridItem(.adaptive(minimum: 100), spacing: 2)]

    var body: some View {
        ZStack {
            PremiumBackground(style: .cool)
            
            ScrollView {
                LazyVGrid(columns: grid, spacing: 2) {
                    ForEach(assets.indices, id: \.self) { index in
                        AssetThumbnail(asset: assets[index], size: 120)
                            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.photo, style: .continuous))
                            .onTapGesture {
                                selectedPhotoIndex = index
                                isCleanModeActive = true
                            }
                    }
                }
                .padding(8)
            }
        }
        .navigationTitle(collection.localizedTitle ?? "앨범")
        .onAppear { fetchAssets() }
        .fullScreenCover(isPresented: $isCleanModeActive) {
            CleanUpView(
                photos: assets,
                startIndex: selectedPhotoIndex,
                isPresented: $isCleanModeActive,
                // 다른 화면(홈·모든 사진)과 같은 실제 휴지통에 넣고 저장한다.
                // 화면 안의 임시 목록에 넣으면 닫는 순간 정리한 내용이 사라진다.
                trashAlbum: Binding(
                    get: { photoManager.trashAssets },
                    set: { photoManager.trashAssets = $0; photoManager.saveTrash() }
                ),
                photoManager: photoManager
            )
        }
    }

    private func fetchAssets() {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let fetch = PHAsset.fetchAssets(in: collection, options: options)
        var temp: [PHAsset] = []
        fetch.enumerateObjects { asset, _, _ in temp.append(asset) }
        self.assets = temp
    }
}

#Preview { AlbumsView() }


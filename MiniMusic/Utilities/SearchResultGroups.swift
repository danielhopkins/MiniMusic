import Foundation

/// What a search actually returned, grouped into the same nine buckets as
/// `ResultCounts` — so a count that looks wrong can be read directly against
/// the items that produced it, and an empty bucket points at which leg of the
/// search (library vs catalog, one category vs another) came back short.
///
/// Every item carries its MusicKit ID and URL, so a specific bad result can be
/// looked up rather than inferred from a title.
struct SearchResultGroups: Codable {
    var librarySongs: [Item] = []
    var libraryAlbums: [Item] = []
    var libraryArtists: [Item] = []
    var libraryPlaylists: [Item] = []
    var songs: [Item] = []
    var albums: [Item] = []
    var artists: [Item] = []
    var playlists: [Item] = []
    var stations: [Item] = []

    struct Item: Codable {
        /// `MusicItemID` raw value — what a catalog or library lookup takes.
        var id: String
        var title: String
        var subtitle: String
        var composer: String?
        /// Apple Music URL, for opening the exact item that came back.
        var url: String?
    }

    var total: Int {
        librarySongs.count + libraryAlbums.count + libraryArtists.count
            + libraryPlaylists.count + songs.count + albums.count + artists.count
            + playlists.count + stations.count
    }

    var isEmpty: Bool { total == 0 }

    /// "Title — Subtitle" for the first few items, library first, matching the
    /// order the results list shows them in.
    func labels(limit: Int) -> [String] {
        let ordered = librarySongs + libraryAlbums + libraryArtists + libraryPlaylists
            + songs + albums + artists + playlists + stations
        return ordered.prefix(limit).map { "\($0.title) — \($0.subtitle)" }
    }

    init(
        librarySongs: [Item] = [], libraryAlbums: [Item] = [], libraryArtists: [Item] = [],
        libraryPlaylists: [Item] = [], songs: [Item] = [], albums: [Item] = [],
        artists: [Item] = [], playlists: [Item] = [], stations: [Item] = []
    ) {
        self.librarySongs = librarySongs
        self.libraryAlbums = libraryAlbums
        self.libraryArtists = libraryArtists
        self.libraryPlaylists = libraryPlaylists
        self.songs = songs
        self.albums = albums
        self.artists = artists
        self.playlists = playlists
        self.stations = stations
    }

    /// Every group is optional on the way in, for the same reason
    /// `ResultCounts`' counts are: a throw here drops the whole history log.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func group(_ key: CodingKeys) throws -> [Item] {
            try container.decodeIfPresent([Item].self, forKey: key) ?? []
        }
        librarySongs = try group(.librarySongs)
        libraryAlbums = try group(.libraryAlbums)
        libraryArtists = try group(.libraryArtists)
        libraryPlaylists = try group(.libraryPlaylists)
        songs = try group(.songs)
        albums = try group(.albums)
        artists = try group(.artists)
        playlists = try group(.playlists)
        stations = try group(.stations)
    }
}

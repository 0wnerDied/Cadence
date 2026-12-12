import Foundation
import Music

enum SongRating: String {
  case like, dislike, neutral
}

enum AccountStep: String {
  case ready, menu, choose, options, form, privacy, submit, verify
}

enum AccountCommand {
  case rate(Track, SongRating)
  case create(String)
  case add(Track)
  case remove(Track, CollectionLink)
  case rename(CollectionLink, String)
  case delete(CollectionLink)

  var destination: URL? {
    switch self {
    case .rate(let track, _), .add(let track): track.shareURL
    case .create: URL(string: "https://music.youtube.com/library/playlists")
    case .remove(_, let list), .rename(let list, _), .delete(let list): list.playlistURL
    }
  }

  var steps: [AccountStep] {
    switch self {
    case .rate: [.ready, .submit, .verify]
    case .create: [.ready, .menu, .form, .privacy, .submit, .verify]
    case .add: [.ready, .menu, .choose, .options, .submit, .verify]
    case .remove: [.ready, .menu, .submit, .verify]
    case .rename: [.ready, .menu, .form, .submit, .verify]
    case .delete: [.ready, .menu, .choose, .submit, .verify]
    }
  }

  var arguments: [String: String] {
    switch self {
    case .rate(let track, let value):
      ["action": "rate", "video": track.id, "value": value.rawValue]
    case .create(let title): ["action": "create", "title": title]
    case .add(let track): ["action": "add", "video": track.id]
    case .remove(let track, let list): ["action": "remove", "video": track.id, "title": list.title]
    case .rename(let list, let title):
      ["action": "rename", "title": list.title, "replacement": title]
    case .delete(let list): ["action": "delete", "title": list.title]
    }
  }
}

enum AccountEditError: String, LocalizedError {
  case unavailable, ambiguous, unconfirmed, privacy, duplicate, notEditable, noPlaylists
  var errorDescription: String? {
    switch self {
    case .unavailable: String(localized: "This action is unavailable in YouTube Music.")
    case .ambiguous: String(localized: "Multiple items match. No change was made.")
    case .unconfirmed:
      String(localized: "YouTube Music did not confirm the change. Refresh before retrying.")
    case .privacy:
      String(localized: "Could not confirm private visibility. No playlist was created.")
    case .duplicate: String(localized: "A playlist with this name already exists.")
    case .notEditable: String(localized: "YouTube Music does not offer editing for this playlist.")
    case .noPlaylists: String(localized: "Create a private playlist in Account first.")
    }
  }
}

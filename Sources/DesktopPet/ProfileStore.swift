import Foundation
import SwiftData

@MainActor
final class ProfileStore {
    static let shared: ProfileStore = {
        do {
            return try ProfileStore(inMemory: false)
        } catch {
            // Fallback to in-memory store so the app remains launchable.
            return try! ProfileStore(inMemory: true)
        }
    }()

    private let container: ModelContainer
    private let context: ModelContext

    init(inMemory: Bool = false) throws {
        let schema = Schema([PetProfile.self, Habit.self])
        let config = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: inMemory,
            cloudKitDatabase: .none
        )
        container = try ModelContainer(for: schema, configurations: [config])
        context = ModelContext(container)
    }

    func save(_ profile: PetProfile) throws {
        context.insert(profile)
        try context.save()
    }

    func save(_ habit: Habit) throws {
        context.insert(habit)
        try context.save()
    }

    func fetchHabits() -> [Habit] {
        let descriptor = FetchDescriptor<Habit>(sortBy: [SortDescriptor(\.createdAt)])
        return (try? context.fetch(descriptor)) ?? []
    }

    func fetchHabits(of type: HabitType) -> [Habit] {
        fetchHabits().filter { $0.type == type }
    }

    func delete(_ habit: Habit) throws {
        context.delete(habit)
        try context.save()
    }

    func fetchActive() -> PetProfile? {
        let descriptor = FetchDescriptor<PetProfile>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        return try? context.fetch(descriptor).first
    }

    func deleteAll() throws {
        let descriptor = FetchDescriptor<PetProfile>()
        let profiles = try context.fetch(descriptor)
        for profile in profiles {
            context.delete(profile)
        }
        try context.save()
    }

    func applicationSupportDirectory() -> URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("DesktopPet", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func cacheDirectory() -> URL {
        let url = applicationSupportDirectory().appendingPathComponent("Cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func atlasDirectory(for profileId: UUID) -> URL {
        let url = applicationSupportDirectory()
            .appendingPathComponent("Atlases", isDirectory: true)
            .appendingPathComponent(profileId.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

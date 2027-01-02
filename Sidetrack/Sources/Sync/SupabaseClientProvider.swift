import Foundation
import Supabase

/// Single shared Supabase client for the app. RLS-gated; the anon key is
/// public-safe by design. `nonisolated` so it can seed a default argument in a
/// nonisolated initializer under SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor.
public enum SupabaseClientProvider {
    nonisolated static let url = URL(string: "https://wyofhmufnttiqyjkrbxi.supabase.co")!
    nonisolated static let key = "sb_publishable_JszmSwhSo_MEC8yue7Z76A_QYwVo84h"
    public nonisolated static let shared = SupabaseClient(supabaseURL: url, supabaseKey: key)
}

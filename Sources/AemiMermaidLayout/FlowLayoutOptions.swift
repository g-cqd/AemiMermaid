/// Configurable Sugiyama layout strategies for ``FlowLayout`` / ``MermaidLayout``.
///
/// Defaults select the frontier algorithms:
/// - **Cycle breaking:** ``CycleBreaking/greedyFAS`` (Eades–Lin–Smyth 1993) — reverses strictly fewer edges on
///   cyclic diagrams than naive DFS back-edge reversal.
/// - **Ranking:** ``Ranking/networkSimplex`` (Gansner–Koutsofios–North–Vo 1993) — minimizes total weighted edge
///   length and virtual dummy nodes across ranks.
/// - **Crossing reduction:** median sweeps + adjacent transpose + optional global 1-node **sifting**
///   (Matuszewski–Schönfeld–Molitor, GD 1999) when ``enableSifting`` is `true`.
/// - **Coordinate placement:** ``Placement/brandesKopf`` (Brandes & Köpf, GD 2001, 4-alignment median) for crisp
///   vertical edge alignment, or ``Placement/isotonicPAV`` for least-squares neighbor centering.
public struct FlowLayoutOptions: Sendable, Equatable {
    public enum CycleBreaking: Sendable, Equatable {
        /// Eades–Lin–Smyth (1993) linear-time Greedy Feedback Arc Set (default).
        case greedyFAS
        /// Classic depth-first search back-edge reversal.
        case dfs
    }

    public enum Ranking: Sendable, Equatable {
        /// Gansner–Koutsofios–North–Vo (1993) Network Simplex minimum-edge-length ranking (default).
        case networkSimplex
        /// Kahn longest-path ranking.
        case longestPath
    }

    public enum Placement: Sendable, Equatable {
        /// Brandes–Köpf (2001) linear-time 4-directional balanced alignment (default).
        case brandesKopf
        /// Pool-Adjacent-Violators isotonic regression centering.
        case isotonicPAV
    }

    public var cycleBreaking: CycleBreaking
    public var ranking: Ranking
    public var placement: Placement
    /// Runs global 1-node sifting (Matuszewski et al., GD 1999) after median+transpose sweeps.
    public var enableSifting: Bool

    public init(
        cycleBreaking: CycleBreaking = .greedyFAS,
        ranking: Ranking = .networkSimplex,
        placement: Placement = .brandesKopf,
        enableSifting: Bool = true
    ) {
        self.cycleBreaking = cycleBreaking
        self.ranking = ranking
        self.placement = placement
        self.enableSifting = enableSifting
    }

    /// Frontier default: Greedy-FAS + Network Simplex + Sifting + Brandes–Köpf.
    public static let `default` = FlowLayoutOptions()

    /// Legacy Sugiyama baseline: DFS + Longest-Path + Median/Transpose + Isotonic PAV.
    public static let legacy = FlowLayoutOptions(
        cycleBreaking: .dfs,
        ranking: .longestPath,
        placement: .isotonicPAV,
        enableSifting: false
    )
}

enum SessionPhase: Equatable {
    case launching
    case selectingProfile
    case choosingProfile
    case ready
    case failed(String)
}

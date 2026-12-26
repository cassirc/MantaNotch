import Foundation

/// Italiano se è la lingua scelta per l'app o per il Mac, altrimenti inglese.
let isItalian = Bundle.main.preferredLocalizations.first?.hasPrefix("it") ?? false

/// Ogni testo visibile passa da qui, con le due lingue affiancate.
func tr(_ italian: String, _ english: String) -> String { isItalian ? italian : english }

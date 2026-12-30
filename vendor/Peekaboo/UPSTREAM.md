Source: https://github.com/openclaw/Peekaboo
Revision: efd65b5814f722c6b1715271dab2b6a3902ec9a4
License: MIT (LICENSE)
Only the four public library source trees and their original manifest are vendored. No CLI, assistant, agent runtime or installer. VoiceAction currently calls OCRService only.

Local adaptation in ObservationOCRService.swift: targeted crops use accurate Apple Vision recognition (with upstream fast fallback) and accurate requests automatically detect language. Real French button tests exposed constant 0.5 confidence and split words in upstream fast mode. The upstream execution coordinator, deadlines, cancellation and geometry mapping remain intact.

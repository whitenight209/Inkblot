import CryptoKit
import Foundation

// Run only on the release machine. Never put the private key in the checkout.
let args = CommandLine.arguments
guard args.count == 3 else { fatalError("usage: swift Tools/SignUpdate.swift KEY init|ZIP") }
let file = URL(fileURLWithPath: args[1])
if args[2] == "init" {
  umask(0o077)
  let key = Curve25519.Signing.PrivateKey()
  try key.rawRepresentation.write(to: file, options: .withoutOverwriting)
  print(key.publicKey.rawRepresentation.base64EncodedString())
} else {
  let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: file))
  let zip = URL(fileURLWithPath: args[2])
  let signature = try key.signature(for: Data(contentsOf: zip))
  try signature.write(to: zip.appendingPathExtension("sig"), options: .atomic)
}

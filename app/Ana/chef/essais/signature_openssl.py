"""Vérifier (et, pour les essais seulement, fabriquer) une signature ECDSA P-256 avec la commande openssl du Mac.

Sert de vérificateur INDÉPENDANT dans les essais de la preuve du téléphone : la signature faite par le téléphone
(Android Keystore) doit être reconnue par un autre outil que celui qui l'a faite. Le vrai vérificateur sera VoiceAction
(CryptoKit). Formats du contrat : clé publique en SubjectPublicKeyInfo DER, signature en DER, sur SHA-256 des octets.
"""
import subprocess
import tempfile
from pathlib import Path


def _lancer(*args):
    return subprocess.run(["openssl", *args], capture_output=True, text=True)


def verifier(cle_publique_der, octets, signature_der):
    """Vrai si la signature est bien celle de ces octets par la clé privée qui va avec cette clé publique."""
    with tempfile.TemporaryDirectory() as d:
        d = Path(d)
        (d / "cle.der").write_bytes(cle_publique_der)
        (d / "octets").write_bytes(octets)
        (d / "signature.der").write_bytes(signature_der)
        if _lancer("ec", "-pubin", "-inform", "DER", "-in", str(d / "cle.der"), "-out", str(d / "cle.pem")).returncode:
            return False
        r = _lancer("dgst", "-sha256", "-verify", str(d / "cle.pem"), "-signature", str(d / "signature.der"), str(d / "octets"))
        return r.returncode == 0 and "Verified OK" in r.stdout


class CleDEssai:
    """Une paire de clés jetable, pour jouer le téléphone dans un essai sans téléphone. Jamais dans le vrai programme."""

    def __init__(self):
        self._dossier = tempfile.TemporaryDirectory()
        d = Path(self._dossier.name)
        self._privee = d / "privee.pem"
        assert _lancer("ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", str(self._privee)).returncode == 0
        assert _lancer("ec", "-in", str(self._privee), "-pubout", "-outform", "DER", "-out", str(d / "publique.der")).returncode == 0
        self.publique_der = (d / "publique.der").read_bytes()

    def signer(self, octets):
        d = Path(self._dossier.name)
        (d / "octets").write_bytes(octets)
        assert _lancer("dgst", "-sha256", "-sign", str(self._privee), "-out", str(d / "signature.der"), str(d / "octets")).returncode == 0
        return (d / "signature.der").read_bytes()

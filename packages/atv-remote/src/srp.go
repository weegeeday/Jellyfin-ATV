package main

import (
	"crypto/rand"
	"crypto/sha512"
	"crypto/subtle"
	"encoding/hex"
	"fmt"
	"math/big"
)

// RFC 5054 3072-bit safe prime (384 bytes) used by HAP Pair-Setup.
const srpPrime3072Hex = "" +
	"FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD129024E088A67CC74" +
	"020BBEA63B139B22514A08798E3404DDEF9519B3CD3A431B302B0A6DF25F1437" +
	"4FE1356D6D51C245E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED" +
	"EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3DC2007CB8A163BF05" +
	"98DA48361C55D39A69163FA8FD24CF5F83655D23DCA3AD961C62F356208552BB" +
	"9ED529077096966D670C354E4ABC9804F1746C08CA18217C32905E462E36CE3B" +
	"E39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9DE2BCBF695581718" +
	"3995497CEA956AE515D2261898FA051015728E5A8AAAC42DAD33170D04507A33" +
	"A85521ABDF1CBA64ECFB850458DBEF0A8AEA71575D060C7DB3970F85A6E1E4C7" +
	"ABF5AE8CDB0933D71E8C94E04A25619DCEE3D2261AD2EE6BF12FFA06D98A0864" +
	"D87602733EC86A64521F2B18177B200CBBE117577A615D6C770988C0BAD946E2" +
	"08E24FA074E5AB3143DB5BFCE0FD108E4B82D120A93AD2CAFFFFFFFFFFFFFFFF"

const srpPadLen = 384

var (
	srpN         *big.Int
	srpG         = big.NewInt(5)
	srpK         *big.Int
	srpGroupHash []byte
)

func init() {
	nBytes, err := hex.DecodeString(srpPrime3072Hex)
	if err != nil || len(nBytes) != srpPadLen {
		panic("srp: invalid 3072-bit prime")
	}
	srpN = new(big.Int).SetBytes(nBytes)

	// k = SHA512(PAD(N) || PAD(g))
	kHash := sha512Multi(srpPad(srpN), srpPad(srpG))
	srpK = new(big.Int).SetBytes(kHash)

	// groupHash = SHA512(PAD(N)) xor SHA512([]byte{5})
	hN := sha512Multi(srpPad(srpN))
	hG := sha512Multi([]byte{5})
	srpGroupHash = make([]byte, len(hN))
	for i := range hN {
		srpGroupHash[i] = hN[i] ^ hG[i]
	}
}

func srpPad(v *big.Int) []byte {
	b := v.Bytes()
	if len(b) >= srpPadLen {
		return b[len(b)-srpPadLen:]
	}
	out := make([]byte, srpPadLen)
	copy(out[srpPadLen-len(b):], b)
	return out
}

func sha512Multi(parts ...[]byte) []byte {
	h := sha512.New()
	for _, p := range parts {
		h.Write(p)
	}
	return h.Sum(nil)
}

// SRPServer implements HAP Pair-Setup SRP-6a (RFC 5054 3072-bit, g=5, SHA-512).
type SRPServer struct {
	username []byte
	salt     []byte
	v        *big.Int
	b        *big.Int
	pubB     []byte // PAD(B)
	sessionK []byte
	proofM1  []byte
	proofM2  []byte
}

func NewSRPServer(username, password string) (*SRPServer, error) {
	salt := make([]byte, 16)
	if _, err := rand.Read(salt); err != nil {
		return nil, err
	}
	secret := make([]byte, 32)
	if _, err := rand.Read(secret); err != nil {
		return nil, err
	}

	userBytes := []byte(username)
	// x = H(salt || H(username || ":" || password))
	inner := sha512Multi(userBytes, []byte(":"), []byte(password))
	xBytes := sha512Multi(salt, inner)
	x := new(big.Int).SetBytes(xBytes)

	// v = g^x mod N
	v := new(big.Int).Exp(srpG, x, srpN)

	// b = H(PAD(secret) || PAD(v))
	bBytes := sha512Multi(srpPad(new(big.Int).SetBytes(secret)), srpPad(v))
	b := new(big.Int).SetBytes(bBytes)

	// B = (k*v + g^b) mod N
	kv := new(big.Int).Mul(srpK, v)
	gb := new(big.Int).Exp(srpG, b, srpN)
	B := new(big.Int).Add(kv, gb)
	B.Mod(B, srpN)

	return &SRPServer{
		username: userBytes,
		salt:     salt,
		v:        v,
		b:        b,
		pubB:     srpPad(B),
	}, nil
}

func (s *SRPServer) Salt() []byte      { return s.salt }
func (s *SRPServer) PublicKey() []byte { return s.pubB }
func (s *SRPServer) SessionKey() []byte { return s.sessionK }
func (s *SRPServer) ServerProof() []byte { return s.proofM2 }

func (s *SRPServer) ProcessClient(clientPubA []byte, clientProofM1 []byte) error {
	if len(clientPubA) == 0 || len(clientPubA) > srpPadLen {
		return fmt.Errorf("srp: invalid client public key length %d", len(clientPubA))
	}
	A := new(big.Int).SetBytes(clientPubA)
	if A.Cmp(big.NewInt(1)) <= 0 || A.Cmp(srpN) >= 0 {
		return fmt.Errorf("srp: client public key out of range")
	}

	// u = H(PAD(A) || PAD(B))
	uBytes := sha512Multi(srpPad(A), s.pubB)
	u := new(big.Int).SetBytes(uBytes)

	// S = (A * v^u)^b mod N
	vu := new(big.Int).Exp(s.v, u, srpN)
	base := new(big.Int).Mul(A, vu)
	base.Mod(base, srpN)
	S := new(big.Int).Exp(base, s.b, srpN)

	// K = H(PAD(S))
	K := sha512Multi(srpPad(S))

	// M1 = H((H(N) xor H(g)) || H(I) || salt || A_raw || PAD(B) || K)
	M1 := sha512Multi(srpGroupHash, sha512Multi(s.username), s.salt, clientPubA, s.pubB, K)

	if len(clientProofM1) != len(M1) || subtle.ConstantTimeCompare(clientProofM1, M1) != 1 {
		// Also try padded A just in case a client padded A differently
		M1Pad := sha512Multi(srpGroupHash, sha512Multi(s.username), s.salt, srpPad(A), s.pubB, K)
		if len(clientProofM1) != len(M1Pad) || subtle.ConstantTimeCompare(clientProofM1, M1Pad) != 1 {
			return fmt.Errorf("srp: client proof M1 mismatch")
		}
		M1 = M1Pad
	}

	// M2 = H(A_raw || M1 || K)
	M2 := sha512Multi(clientPubA, M1, K)

	s.sessionK = K
	s.proofM1 = M1
	s.proofM2 = M2
	return nil
}

package main

import (
	"bytes"
	"fmt"
)

// HAP TLV8 tags.
const (
	TLVMethod        byte = 0x00
	TLVIdentifier    byte = 0x01
	TLVSalt          byte = 0x02
	TLVPublicKey     byte = 0x03
	TLVProof         byte = 0x04
	TLVEncryptedData byte = 0x05
	TLVSeqNo         byte = 0x06
	TLVError         byte = 0x07
	TLVBackOff       byte = 0x08
	TLVCertificate   byte = 0x09
	TLVSignature     byte = 0x0A
	TLVPermissions   byte = 0x0B
	TLVInfo          byte = 0x11 // Apple internal extra OPACK info in M6
	TLVFlags         byte = 0x13
	TLVReserved27    byte = 0x1B // 27: \x01 in Companion PS M2
)

// HAP Error codes.
const (
	HAPErrUnknown        byte = 0x01
	HAPErrAuthentication byte = 0x02
	HAPErrBackOff        byte = 0x03
	HAPErrMaxPeers       byte = 0x04
	HAPErrMaxTries       byte = 0x05
	HAPErrUnavailable    byte = 0x06
	HAPErrBusy           byte = 0x07
)

// TLVItem preserves insertion order when encoding.
type TLVItem struct {
	Tag   byte
	Value []byte
}

func ReadTLV8(data []byte) (map[byte][]byte, error) {
	res := make(map[byte][]byte)
	pos := 0
	for pos < len(data) {
		if pos+2 > len(data) {
			return nil, fmt.Errorf("tlv8: truncated header at %d", pos)
		}
		tag := data[pos]
		length := int(data[pos+1])
		pos += 2
		if pos+length > len(data) {
			return nil, fmt.Errorf("tlv8: truncated value for tag 0x%02x (need %d, have %d)", tag, length, len(data)-pos)
		}
		chunk := data[pos : pos+length]
		pos += length
		res[tag] = append(res[tag], chunk...)
	}
	return res, nil
}

func WriteTLV8(items ...TLVItem) []byte {
	var buf bytes.Buffer
	for _, it := range items {
		val := it.Value
		if len(val) == 0 {
			buf.WriteByte(it.Tag)
			buf.WriteByte(0)
			continue
		}
		for len(val) > 0 {
			n := len(val)
			if n > 255 {
				n = 255
			}
			buf.WriteByte(it.Tag)
			buf.WriteByte(byte(n))
			buf.Write(val[:n])
			val = val[n:]
		}
	}
	return buf.Bytes()
}

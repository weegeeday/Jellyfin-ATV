package main

import (
	"bytes"
	"encoding/binary"
	"fmt"
	"math"
)

// OPACKUUID represents a 16-byte OPACK UUID (tag 0x05).
type OPACKUUID [16]byte

// OPACKPack encodes a Go value into Apple OPACK binary format.
// Supported types: nil, bool, OPACKUUID, int, int64, uint64, float64,
// string, []byte, []interface{}, map[string]interface{}.
func OPACKPack(v interface{}) ([]byte, error) {
	var objs [][]byte
	return opackPackValue(v, &objs)
}

func opackPackValue(v interface{}, objs *[][]byte) ([]byte, error) {
	var b []byte

	switch val := v.(type) {
	case nil:
		b = []byte{0x04}
	case bool:
		if val {
			b = []byte{0x01}
		} else {
			b = []byte{0x02}
		}
	case OPACKUUID:
		b = make([]byte, 17)
		b[0] = 0x05
		copy(b[1:], val[:])
	case int:
		b = opackPackInt(int64(val))
	case int64:
		b = opackPackInt(val)
	case uint64:
		b = opackPackUint(val)
	case float64:
		b = make([]byte, 9)
		b[0] = 0x36
		binary.LittleEndian.PutUint64(b[1:], math.Float64bits(val))
	case string:
		raw := []byte(val)
		n := len(raw)
		switch {
		case n <= 0x20:
			b = append([]byte{byte(0x40 + n)}, raw...)
		case n <= 0xFF:
			b = append([]byte{0x61, byte(n)}, raw...)
		case n <= 0xFFFF:
			hdr := []byte{0x62, 0, 0}
			binary.LittleEndian.PutUint16(hdr[1:], uint16(n))
			b = append(hdr, raw...)
		case n <= 0xFFFFFF:
			hdr := []byte{0x63, byte(n), byte(n >> 8), byte(n >> 16)}
			b = append(hdr, raw...)
		default:
			hdr := []byte{0x64, 0, 0, 0, 0}
			binary.LittleEndian.PutUint32(hdr[1:], uint32(n))
			b = append(hdr, raw...)
		}
	case []byte:
		n := len(val)
		switch {
		case n <= 0x20:
			b = append([]byte{byte(0x70 + n)}, val...)
		case n <= 0xFF:
			b = append([]byte{0x91, byte(n)}, val...)
		case n <= 0xFFFF:
			hdr := []byte{0x92, 0, 0}
			binary.LittleEndian.PutUint16(hdr[1:], uint16(n))
			b = append(hdr, val...)
		default:
			hdr := []byte{0x93, 0, 0, 0, 0}
			binary.LittleEndian.PutUint32(hdr[1:], uint32(n))
			b = append(hdr, val...)
		}
	case []interface{}:
		n := len(val)
		cnt := n
		if cnt > 0x0F {
			cnt = 0x0F
		}
		var buf bytes.Buffer
		buf.WriteByte(byte(0xD0 + cnt))
		for _, item := range val {
			eb, err := opackPackValue(item, objs)
			if err != nil {
				return nil, err
			}
			buf.Write(eb)
		}
		if n >= 0x0F {
			buf.WriteByte(0x03)
		}
		return buf.Bytes(), nil
	case map[string]interface{}:
		n := len(val)
		cnt := n
		if cnt > 0x0F {
			cnt = 0x0F
		}
		var buf bytes.Buffer
		buf.WriteByte(byte(0xE0 + cnt))
		for k, item := range val {
			kb, err := opackPackValue(k, objs)
			if err != nil {
				return nil, err
			}
			vb, err := opackPackValue(item, objs)
			if err != nil {
				return nil, err
			}
			buf.Write(kb)
			buf.Write(vb)
		}
		if n >= 0x0F {
			buf.WriteByte(0x03)
		}
		return buf.Bytes(), nil
	default:
		return nil, fmt.Errorf("opack: unsupported type %T", v)
	}

	// Object list deduplication (for items > 1 byte, matching Apple CoreUtils / pyatv)
	if len(b) > 1 {
		for idx, existing := range *objs {
			if bytes.Equal(existing, b) {
				switch {
				case idx < 0x21:
					return []byte{byte(0xA0 + idx)}, nil
				case idx <= 0xFF:
					return []byte{0xC1, byte(idx)}, nil
				case idx <= 0xFFFF:
					out := []byte{0xC2, 0, 0}
					binary.LittleEndian.PutUint16(out[1:], uint16(idx))
					return out, nil
				default:
					out := []byte{0xC3, 0, 0, 0, 0}
					binary.LittleEndian.PutUint32(out[1:], uint32(idx))
					return out, nil
				}
			}
		}
		*objs = append(*objs, b)
	}
	return b, nil
}

func opackPackInt(v int64) []byte {
	// Apple CoreUtils OPACK 0x30/0x31/0x32/0x33 are signed little-endian integers.
	// Using 0x32 for values >= 0x80000000 causes CoreUtils to decode them as negative,
	// breaking _x transaction ID matching 50% of the time!
	if v >= 0 && v < 0x28 {
		return []byte{byte(v + 8)}
	}
	if v >= 0 && v <= 0x7F {
		return []byte{0x30, byte(v)}
	}
	if v >= 0 && v <= 0x7FFF {
		b := []byte{0x31, 0, 0}
		binary.LittleEndian.PutUint16(b[1:], uint16(v))
		return b
	}
	if v >= 0 && v <= 0x7FFFFFFF {
		b := []byte{0x32, 0, 0, 0, 0}
		binary.LittleEndian.PutUint32(b[1:], uint32(v))
		return b
	}
	b := []byte{0x33, 0, 0, 0, 0, 0, 0, 0, 0}
	binary.LittleEndian.PutUint64(b[1:], uint64(v))
	return b
}

func opackPackUint(v uint64) []byte {
	if v < 0x28 {
		return []byte{byte(v + 8)}
	}
	if v <= 0xFF {
		return []byte{0x30, byte(v)}
	}
	if v <= 0xFFFF {
		b := []byte{0x31, 0, 0}
		binary.LittleEndian.PutUint16(b[1:], uint16(v))
		return b
	}
	if v <= 0xFFFFFFFF {
		b := []byte{0x32, 0, 0, 0, 0}
		binary.LittleEndian.PutUint32(b[1:], uint32(v))
		return b
	}
	b := []byte{0x33, 0, 0, 0, 0, 0, 0, 0, 0}
	binary.LittleEndian.PutUint64(b[1:], v)
	return b
}

// OPACKUnpack decodes an OPACK payload into Go values.
func OPACKUnpack(data []byte) (interface{}, error) {
	var objs []interface{}
	val, _, err := opackUnpackValue(data, &objs)
	return val, err
}

func opackUnpackValue(data []byte, objs *[]interface{}) (interface{}, []byte, error) {
	if len(data) == 0 {
		return nil, nil, fmt.Errorf("opack: unexpected EOF")
	}
	tag := data[0]
	var val interface{}
	var rem []byte
	addObj := true

	switch {
	case tag == 0x01:
		val, rem, addObj = true, data[1:], false
	case tag == 0x02:
		val, rem, addObj = false, data[1:], false
	case tag == 0x04:
		val, rem, addObj = nil, data[1:], false
	case tag == 0x05:
		if len(data) < 17 {
			return nil, nil, fmt.Errorf("opack: truncated UUID")
		}
		var u OPACKUUID
		copy(u[:], data[1:17])
		val, rem = u, data[17:]
	case tag == 0x06:
		if len(data) < 9 {
			return nil, nil, fmt.Errorf("opack: truncated date")
		}
		val = int64(binary.LittleEndian.Uint64(data[1:9]))
		rem = data[9:]
	case tag >= 0x08 && tag <= 0x2F:
		val, rem, addObj = int64(tag-8), data[1:], false
	case tag == 0x35:
		if len(data) < 5 {
			return nil, nil, fmt.Errorf("opack: truncated float32")
		}
		val = float64(math.Float32frombits(binary.LittleEndian.Uint32(data[1:5])))
		rem = data[5:]
	case tag == 0x36:
		if len(data) < 9 {
			return nil, nil, fmt.Errorf("opack: truncated float64")
		}
		val = math.Float64frombits(binary.LittleEndian.Uint64(data[1:9]))
		rem = data[9:]
	case (tag & 0xF0) == 0x30:
		nbytes := 1 << (tag & 0x0F)
		if len(data) < 1+nbytes {
			return nil, nil, fmt.Errorf("opack: truncated int (%d bytes)", nbytes)
		}
		switch nbytes {
		case 1:
			val = int64(data[1])
		case 2:
			val = int64(binary.LittleEndian.Uint16(data[1:3]))
		case 4:
			val = int64(binary.LittleEndian.Uint32(data[1:5]))
		case 8:
			val = int64(binary.LittleEndian.Uint64(data[1:9]))
		default:
			return nil, nil, fmt.Errorf("opack: unsupported int width %d", nbytes)
		}
		rem = data[1+nbytes:]
	case tag >= 0x40 && tag <= 0x60:
		n := int(tag - 0x40)
		if len(data) < 1+n {
			return nil, nil, fmt.Errorf("opack: truncated short string")
		}
		val, rem = string(data[1:1+n]), data[1+n:]
		if n == 0 {
			addObj = false
		}
	case tag >= 0x61 && tag <= 0x64:
		nlen := int(tag & 0x0F)
		if len(data) < 1+nlen {
			return nil, nil, fmt.Errorf("opack: truncated string len")
		}
		n := readLEUint(data[1 : 1+nlen])
		if len(data) < 1+nlen+int(n) {
			return nil, nil, fmt.Errorf("opack: truncated string body")
		}
		val, rem = string(data[1+nlen:1+nlen+int(n)]), data[1+nlen+int(n):]
	case tag >= 0x70 && tag <= 0x90:
		n := int(tag - 0x70)
		if len(data) < 1+n {
			return nil, nil, fmt.Errorf("opack: truncated short bytes")
		}
		cp := make([]byte, n)
		copy(cp, data[1:1+n])
		val, rem = cp, data[1+n:]
		if n == 0 {
			addObj = false
		}
	case tag >= 0x91 && tag <= 0x94:
		nlen := 1 << ((tag & 0x0F) - 1)
		if len(data) < 1+nlen {
			return nil, nil, fmt.Errorf("opack: truncated bytes len")
		}
		n := readLEUint(data[1 : 1+nlen])
		if len(data) < 1+nlen+int(n) {
			return nil, nil, fmt.Errorf("opack: truncated bytes body")
		}
		cp := make([]byte, int(n))
		copy(cp, data[1+nlen:1+nlen+int(n)])
		val, rem = cp, data[1+nlen+int(n):]
	case (tag & 0xF0) == 0xD0:
		count := int(tag & 0x0F)
		ptr := data[1:]
		var out []interface{}
		if count == 0x0F {
			for len(ptr) > 0 && ptr[0] != 0x03 {
				var elem interface{}
				var err error
				elem, ptr, err = opackUnpackValue(ptr, objs)
				if err != nil {
					return nil, nil, err
				}
				out = append(out, elem)
			}
			if len(ptr) == 0 {
				return nil, nil, fmt.Errorf("opack: unterminated list")
			}
			ptr = ptr[1:]
		} else {
			out = make([]interface{}, 0, count)
			for i := 0; i < count; i++ {
				var elem interface{}
				var err error
				elem, ptr, err = opackUnpackValue(ptr, objs)
				if err != nil {
					return nil, nil, err
				}
				out = append(out, elem)
			}
		}
		val, rem, addObj = out, ptr, false
	case (tag & 0xF0) == 0xE0:
		count := int(tag & 0x0F)
		ptr := data[1:]
		out := make(map[string]interface{})
		if count == 0x0F {
			for len(ptr) > 0 && ptr[0] != 0x03 {
				var k, v interface{}
				var err error
				k, ptr, err = opackUnpackValue(ptr, objs)
				if err != nil {
					return nil, nil, err
				}
				v, ptr, err = opackUnpackValue(ptr, objs)
				if err != nil {
					return nil, nil, err
				}
				out[fmt.Sprintf("%v", k)] = v
			}
			if len(ptr) == 0 {
				return nil, nil, fmt.Errorf("opack: unterminated dict")
			}
			ptr = ptr[1:]
		} else {
			for i := 0; i < count; i++ {
				var k, v interface{}
				var err error
				k, ptr, err = opackUnpackValue(ptr, objs)
				if err != nil {
					return nil, nil, err
				}
				v, ptr, err = opackUnpackValue(ptr, objs)
				if err != nil {
					return nil, nil, err
				}
				out[fmt.Sprintf("%v", k)] = v
			}
		}
		val, rem, addObj = out, ptr, false
	case tag >= 0xA0 && tag <= 0xC0:
		idx := int(tag - 0xA0)
		if idx >= len(*objs) {
			return nil, nil, fmt.Errorf("opack: uid %d out of range (%d)", idx, len(*objs))
		}
		val, rem, addObj = (*objs)[idx], data[1:], false
	case tag >= 0xC1 && tag <= 0xC4:
		nlen := int(tag - 0xC0)
		if len(data) < 1+nlen {
			return nil, nil, fmt.Errorf("opack: truncated uid")
		}
		idx := int(readLEUint(data[1 : 1+nlen]))
		if idx >= len(*objs) {
			return nil, nil, fmt.Errorf("opack: uid %d out of range (%d)", idx, len(*objs))
		}
		val, rem, addObj = (*objs)[idx], data[1+nlen:], false
	default:
		return nil, nil, fmt.Errorf("opack: unknown tag 0x%02x", tag)
	}

	if addObj {
		*objs = append(*objs, val)
	}
	return val, rem, nil
}

func readLEUint(b []byte) uint64 {
	var v uint64
	for i := len(b) - 1; i >= 0; i-- {
		v = (v << 8) | uint64(b[i])
	}
	return v
}

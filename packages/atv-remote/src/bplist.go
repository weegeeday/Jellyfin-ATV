package main

import (
	"bytes"
	"encoding/binary"
	"fmt"
	"unicode/utf16"
)

// Minimal Apple Binary Plist (bplist00) encoder & decoder tailored for
// RemoteTextInput (RTIKeyedArchiver) payloads (_tiStarted, _tiStopped, _tiC).

type bpUID uint32

type bpDictEntry struct {
	Key string
	Val interface{}
}

type bpDict []bpDictEntry

// --- bplist00 Encoder ---

type bpEncoder struct {
	objects []interface{}
}

func (e *bpEncoder) add(v interface{}) int {
	idx := len(e.objects)
	e.objects = append(e.objects, v)
	return idx
}

func encodeBPList(root interface{}) []byte {
	enc := &bpEncoder{}
	// Flatten object graph into table (BFS/DFS)
	type slot struct {
		val interface{}
	}
	var table []interface{}
	var flatten func(v interface{}) int
	flatten = func(v interface{}) int {
		idx := len(table)
		table = append(table, nil)
		switch x := v.(type) {
		case []interface{}:
			refs := make([]int, len(x))
			for i, item := range x {
				refs[i] = flatten(item)
			}
			table[idx] = refs
		case bpDict:
			krefs := make([]int, len(x))
			vrefs := make([]int, len(x))
			for i, ent := range x {
				krefs[i] = flatten(ent.Key)
				vrefs[i] = flatten(ent.Val)
			}
			table[idx] = [2][]int{krefs, vrefs}
		default:
			table[idx] = v
		}
		return idx
	}
	_ = enc
	flatten(root)

	refSize := 1
	if len(table) >= 256 {
		refSize = 2
	}

	var buf bytes.Buffer
	buf.WriteString("bplist00")
	offsets := make([]uint64, len(table))

	writeIntObj := func(v int64) {
		switch {
		case v >= 0 && v <= 0xFF:
			buf.WriteByte(0x10)
			buf.WriteByte(byte(v))
		case v >= 0 && v <= 0xFFFF:
			buf.WriteByte(0x11)
			var b [2]byte
			binary.BigEndian.PutUint16(b[:], uint16(v))
			buf.Write(b[:])
		case v >= 0 && v <= 0xFFFFFFFF:
			buf.WriteByte(0x12)
			var b [4]byte
			binary.BigEndian.PutUint32(b[:], uint32(v))
			buf.Write(b[:])
		default:
			buf.WriteByte(0x13)
			var b [8]byte
			binary.BigEndian.PutUint64(b[:], uint64(v))
			buf.Write(b[:])
		}
	}

	writeMarkerLen := func(high byte, n int) {
		if n < 15 {
			buf.WriteByte(high | byte(n))
		} else {
			buf.WriteByte(high | 0x0F)
			writeIntObj(int64(n))
		}
	}

	writeRef := func(r int) {
		if refSize == 1 {
			buf.WriteByte(byte(r))
		} else {
			var b [2]byte
			binary.BigEndian.PutUint16(b[:], uint16(r))
			buf.Write(b[:])
		}
	}

	for i, obj := range table {
		offsets[i] = uint64(buf.Len())
		switch x := obj.(type) {
		case nil:
			buf.WriteByte(0x00)
		case bool:
			if x {
				buf.WriteByte(0x09)
			} else {
				buf.WriteByte(0x08)
			}
		case int:
			writeIntObj(int64(x))
		case int64:
			writeIntObj(x)
		case bpUID:
			if x <= 0xFF {
				buf.WriteByte(0x80)
				buf.WriteByte(byte(x))
			} else {
				buf.WriteByte(0x81)
				var b [2]byte
				binary.BigEndian.PutUint16(b[:], uint16(x))
				buf.Write(b[:])
			}
		case []byte:
			writeMarkerLen(0x40, len(x))
			buf.Write(x)
		case string:
			isASCII := true
			for j := 0; j < len(x); j++ {
				if x[j] >= 0x80 {
					isASCII = false
					break
				}
			}
			if isASCII {
				writeMarkerLen(0x50, len(x))
				buf.WriteString(x)
			} else {
				u16 := utf16.Encode([]rune(x))
				writeMarkerLen(0x60, len(u16))
				for _, ch := range u16 {
					buf.WriteByte(byte(ch >> 8))
					buf.WriteByte(byte(ch))
				}
			}
		case []int: // array refs
			writeMarkerLen(0xA0, len(x))
			for _, r := range x {
				writeRef(r)
			}
		case [2][]int: // dict refs
			krefs, vrefs := x[0], x[1]
			writeMarkerLen(0xD0, len(krefs))
			for _, r := range krefs {
				writeRef(r)
			}
			for _, r := range vrefs {
				writeRef(r)
			}
		}
	}

	offsetTableOffset := uint64(buf.Len())
	offsetIntSize := byte(2)
	if offsetTableOffset > 0xFFFF {
		offsetIntSize = 4
	}
	for _, off := range offsets {
		if offsetIntSize == 2 {
			var b [2]byte
			binary.BigEndian.PutUint16(b[:], uint16(off))
			buf.Write(b[:])
		} else {
			var b [4]byte
			binary.BigEndian.PutUint32(b[:], uint32(off))
			buf.Write(b[:])
		}
	}

	// 32-byte trailer
	var trailer [32]byte
	trailer[6] = offsetIntSize
	trailer[7] = byte(refSize)
	binary.BigEndian.PutUint64(trailer[8:16], uint64(len(table)))
	binary.BigEndian.PutUint64(trailer[16:24], 0) // top object index 0
	binary.BigEndian.PutUint64(trailer[24:32], offsetTableOffset)
	buf.Write(trailer[:])
	return buf.Bytes()
}

// BuildRTISessionPayload creates an RTIKeyedArchiver bplist00 for _tiStarted/_tiStopped.
func BuildRTISessionPayload(sessionUUID [16]byte, text string, secure bool, title string) []byte {
	if title == "" {
		title = "Apple TV"
	}
	// TITextInputTraits mask: bit 2 (0x4) = secureTextEntry on UIKit/TextInput
	mask := 0
	if secure {
		mask = 4
	}

	objects := []interface{}{
		"$null", // 0
		bpDict{ // 1: NSUUID
			{Key: "NS.uuidbytes", Val: sessionUUID[:]},
			{Key: "$class", Val: bpUID(2)},
		},
		bpDict{ // 2: NSUUID class
			{Key: "$classname", Val: "NSUUID"},
			{Key: "$classes", Val: []interface{}{"NSUUID", "NSObject"}},
		},
		bpDict{ // 3: RTIDocumentTraits
			{Key: "title", Val: bpUID(4)},
			{Key: "textInputTraits", Val: bpUID(5)},
			{Key: "$class", Val: bpUID(7)},
		},
		title, // 4
		bpDict{ // 5: TITextInputTraits
			{Key: "mask", Val: mask},
			{Key: "secureTextEntry", Val: secure},
			{Key: "$class", Val: bpUID(6)},
		},
		bpDict{ // 6: TITextInputTraits class
			{Key: "$classname", Val: "TITextInputTraits"},
			{Key: "$classes", Val: []interface{}{"TITextInputTraits", "NSObject"}},
		},
		bpDict{ // 7: RTIDocumentTraits class
			{Key: "$classname", Val: "RTIDocumentTraits"},
			{Key: "$classes", Val: []interface{}{"RTIDocumentTraits", "NSObject"}},
		},
		bpDict{ // 8: RTIDocumentState
			{Key: "docSt", Val: bpUID(9)},
			{Key: "$class", Val: bpUID(12)},
		},
		bpDict{ // 9: TIDocumentState
			{Key: "contextBeforeInput", Val: bpUID(10)},
			{Key: "$class", Val: bpUID(11)},
		},
		text, // 10
		bpDict{ // 11: TIDocumentState class
			{Key: "$classname", Val: "TIDocumentState"},
			{Key: "$classes", Val: []interface{}{"TIDocumentState", "NSObject"}},
		},
		bpDict{ // 12: RTIDocumentState class
			{Key: "$classname", Val: "RTIDocumentState"},
			{Key: "$classes", Val: []interface{}{"RTIDocumentState", "NSObject"}},
		},
	}

	root := bpDict{
		{Key: "$version", Val: 100000},
		{Key: "$archiver", Val: "RTIKeyedArchiver"},
		{Key: "$top", Val: bpDict{
			{Key: "version", Val: 1},
			{Key: "sessionUUID", Val: bpUID(1)},
			{Key: "documentTraits", Val: bpUID(3)},
			{Key: "documentState", Val: bpUID(8)},
		}},
		{Key: "$objects", Val: objects},
	}

	return encodeBPList(root)
}

// --- bplist00 Decoder ---

func decodeBPList(data []byte) (interface{}, error) {
	if len(data) < 40 || string(data[:8]) != "bplist00" {
		return nil, fmt.Errorf("bplist: invalid header")
	}
	trailer := data[len(data)-32:]
	offSize := int(trailer[6])
	refSize := int(trailer[7])
	numObjects := int(binary.BigEndian.Uint64(trailer[8:16]))
	topObject := int(binary.BigEndian.Uint64(trailer[16:24]))
	offTableStart := int(binary.BigEndian.Uint64(trailer[24:32]))

	if offSize == 0 || refSize == 0 || numObjects <= 0 || offTableStart+numObjects*offSize > len(data)-32 {
		return nil, fmt.Errorf("bplist: corrupt trailer")
	}

	readBE := func(b []byte) uint64 {
		var v uint64
		for _, c := range b {
			v = (v << 8) | uint64(c)
		}
		return v
	}

	offsets := make([]int, numObjects)
	for i := 0; i < numObjects; i++ {
		p := offTableStart + i*offSize
		offsets[i] = int(readBE(data[p : p+offSize]))
	}

	cache := make([]interface{}, numObjects)
	parsed := make([]bool, numObjects)

	var parseObj func(idx int) (interface{}, error)
	readIntAt := func(pos int) (int64, int, error) {
		if pos >= len(data) {
			return 0, pos, fmt.Errorf("bplist: EOF reading int")
		}
		m := data[pos]
		if (m & 0xF0) != 0x10 {
			return 0, pos, fmt.Errorf("bplist: expected int marker, got 0x%02x", m)
		}
		n := 1 << (m & 0x0F)
		if pos+1+n > len(data) {
			return 0, pos, fmt.Errorf("bplist: truncated int")
		}
		v := readBE(data[pos+1 : pos+1+n])
		return int64(v), pos + 1 + n, nil
	}

	readLen := func(pos int) (int, int, error) {
		low := int(data[pos] & 0x0F)
		if low < 15 {
			return low, pos + 1, nil
		}
		v, next, err := readIntAt(pos + 1)
		return int(v), next, err
	}

	parseObj = func(idx int) (interface{}, error) {
		if idx < 0 || idx >= numObjects {
			return nil, fmt.Errorf("bplist: ref %d out of range", idx)
		}
		if parsed[idx] {
			return cache[idx], nil
		}
		pos := offsets[idx]
		if pos >= len(data) {
			return nil, fmt.Errorf("bplist: offset out of range")
		}
		marker := data[pos]
		high := marker & 0xF0
		var val interface{}
		var err error

		switch {
		case marker == 0x00:
			val = nil
		case marker == 0x08:
			val = false
		case marker == 0x09:
			val = true
		case high == 0x10:
			val, _, err = readIntAt(pos)
		case high == 0x20: // real
			val = float64(0)
		case high == 0x30: // date
			val = float64(0)
		case high == 0x40: // data
			n, start, e := readLen(pos)
			if e != nil || start+n > len(data) {
				return nil, fmt.Errorf("bplist: truncated data")
			}
			cp := make([]byte, n)
			copy(cp, data[start:start+n])
			val = cp
		case high == 0x50: // ASCII string
			n, start, e := readLen(pos)
			if e != nil || start+n > len(data) {
				return nil, fmt.Errorf("bplist: truncated ascii")
			}
			val = string(data[start : start+n])
		case high == 0x60: // UTF-16BE string
			n, start, e := readLen(pos)
			if e != nil || start+n*2 > len(data) {
				return nil, fmt.Errorf("bplist: truncated utf16")
			}
			u16 := make([]uint16, n)
			for i := 0; i < n; i++ {
				u16[i] = binary.BigEndian.Uint16(data[start+i*2 : start+i*2+2])
			}
			val = string(utf16.Decode(u16))
		case high == 0x80: // UID
			n := int(marker&0x0F) + 1
			if pos+1+n > len(data) {
				return nil, fmt.Errorf("bplist: truncated uid")
			}
			val = bpUID(readBE(data[pos+1 : pos+1+n]))
		case high == 0xA0: // Array
			n, start, e := readLen(pos)
			if e != nil || start+n*refSize > len(data) {
				return nil, fmt.Errorf("bplist: truncated array")
			}
			arr := make([]interface{}, n)
			for i := 0; i < n; i++ {
				r := int(readBE(data[start+i*refSize : start+(i+1)*refSize]))
				arr[i], err = parseObj(r)
				if err != nil {
					return nil, err
				}
			}
			val = arr
		case high == 0xD0: // Dict
			n, start, e := readLen(pos)
			if e != nil || start+n*2*refSize > len(data) {
				return nil, fmt.Errorf("bplist: truncated dict")
			}
			m := make(map[string]interface{}, n)
			for i := 0; i < n; i++ {
				kr := int(readBE(data[start+i*refSize : start+(i+1)*refSize]))
				vr := int(readBE(data[start+(n+i)*refSize : start+(n+i+1)*refSize]))
				k, e1 := parseObj(kr)
				if e1 != nil {
					return nil, e1
				}
				v, e2 := parseObj(vr)
				if e2 != nil {
					return nil, e2
				}
				m[fmt.Sprintf("%v", k)] = v
			}
			val = m
		default:
			val = nil
		}
		if err != nil {
			return nil, err
		}
		cache[idx] = val
		parsed[idx] = true
		return val, nil
	}

	return parseObj(topObject)
}

// RTITextOp represents decoded keyboard operations from an iPhone _tiC message.
type RTITextOp struct {
	InsertionText       string
	BackwardDeleteCount int
	HasTextToAssert     bool
	TextToAssert        string
	ShouldSubmit        bool
}

func ParseRTITextOp(bplistData []byte) (*RTITextOp, error) {
	raw, err := decodeBPList(bplistData)
	if err != nil {
		return nil, err
	}
	root, ok := raw.(map[string]interface{})
	if !ok {
		return nil, fmt.Errorf("rti: root not a dict")
	}
	objs, ok := root["$objects"].([]interface{})
	if !ok {
		return nil, fmt.Errorf("rti: missing $objects")
	}
	top, ok := root["$top"].(map[string]interface{})
	if !ok {
		return nil, fmt.Errorf("rti: missing $top")
	}

	deref := func(v interface{}) interface{} {
		if u, ok := v.(bpUID); ok {
			if int(u) < len(objs) {
				return objs[int(u)]
			}
		}
		return v
	}

	follow := func(path ...string) interface{} {
		var cur interface{} = top
		for _, k := range path {
			m, ok := cur.(map[string]interface{})
			if !ok {
				return nil
			}
			v, exists := m[k]
			if !exists {
				return nil
			}
			cur = deref(v)
		}
		return cur
	}

	op := &RTITextOp{}
	if ins, ok := follow("textOperations", "keyboardOutput", "insertionText").(string); ok {
		op.InsertionText = ins
	}
	if del := follow("textOperations", "keyboardOutput", "backwardDeletionCount"); del != nil {
		op.BackwardDeleteCount = int(asInt64(del))
	}
	if tta, ok := follow("textOperations", "textToAssert").(string); ok {
		op.HasTextToAssert = true
		op.TextToAssert = tta
	}
	if op.InsertionText == "\n" || op.InsertionText == "\r" {
		op.ShouldSubmit = true
		op.InsertionText = ""
	}
	return op, nil
}

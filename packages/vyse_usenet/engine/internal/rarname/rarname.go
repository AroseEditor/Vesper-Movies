package rarname

import (
	"regexp"
	"strings"
)

var (
	PartPattern = regexp.MustCompile(`^(.+)\.part(\d+)\.rar$`)
	NumericPattern = regexp.MustCompile(`^(.+)\.(\d+)$`)
	RPattern = regexp.MustCompile(`^(.+)\.r(\d+)$`)
	RollVolPattern = regexp.MustCompile(`(?i)^(.+)\.([r-z])(\d{2})$`)

	partPatternNumber    = regexp.MustCompile(`\.part(\d+)\.rar$`)
	rPatternNumber       = regexp.MustCompile(`\.r(\d+)$`)
	rollVolPatternNumber = regexp.MustCompile(`(?i)\.([r-z])(\d{2})$`)
	numericPatternNumber = regexp.MustCompile(`\.(\d+)$`)
)

type Scheme int

const (
	SchemeUnknown Scheme = iota
	SchemePart
	SchemeRoll
	SchemeNumeric
)

func baseName(filename string) string {
	if i := strings.LastIndexAny(filename, `/\`); i >= 0 {
		filename = filename[i+1:]
	}
	if i := strings.LastIndex(filename, "::"); i >= 0 {
		filename = filename[i+2:]
	}
	return filename
}

func parseInt(s string) int {
	num := 0
	for _, r := range s {
		if r >= '0' && r <= '9' {
			num = num*10 + int(r-'0')
		} else {
			return -1
		}
	}
	return num
}

func SetKey(filename string) (string, bool) {
	lower := strings.ToLower(baseName(filename))

	if m := PartPattern.FindStringSubmatch(lower); len(m) > 1 {
		return m[1], true
	}
	if before, ok := strings.CutSuffix(lower, ".rar"); ok {
		return before, true
	}
	if m := RPattern.FindStringSubmatch(lower); len(m) > 1 {
		return m[1], true
	}
	if m := RollVolPattern.FindStringSubmatch(lower); len(m) > 1 {
		return m[1], true
	}
	if m := NumericPattern.FindStringSubmatch(lower); len(m) > 1 {
		return m[1], true
	}
	return "", false
}

func NumericStem(filename string) (string, bool) {
	if m := NumericPattern.FindStringSubmatch(baseName(filename)); len(m) > 1 {
		return m[1], true
	}
	return "", false
}

func VolumeNumber(filename string) (Scheme, int, bool) {
	lower := strings.ToLower(baseName(filename))

	if m := partPatternNumber.FindStringSubmatch(lower); len(m) > 1 {
		if n := parseInt(m[1]); n >= 0 {
			return SchemePart, n, true
		}
	}
	if strings.HasSuffix(lower, ".rar") {
		return SchemeRoll, 0, true
	}
	if m := rollVolPatternNumber.FindStringSubmatch(lower); len(m) > 2 {
		letter := m[1][0]
		if nn := parseInt(m[2]); nn >= 0 {
			return SchemeRoll, 1 + int(letter-'r')*100 + nn, true
		}
	}
	if m := rPatternNumber.FindStringSubmatch(lower); len(m) > 1 {
		if n := parseInt(m[1]); n >= 0 {
			return SchemeRoll, n + 1, true
		}
	}
	if m := numericPatternNumber.FindStringSubmatch(lower); len(m) > 1 {
		if n := parseInt(m[1]); n >= 0 {
			return SchemeNumeric, n, true
		}
	}
	return SchemeUnknown, 0, false
}

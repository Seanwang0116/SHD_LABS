# Reformat the register dump of tb_prog.v ("x10 = 00000037" lines) into a grid:
#   x0-x7 | x8-x15 | x16-x23 | x24-x31   (one column per 8 registers)
# Each register shows its ABI name, the value in hex, and the value as an
# unsigned decimal. Every other line passes through unchanged.
# Used by run_prog.sh and step.sh:  vvp ... | awk -f sim/regs.awk
BEGIN {
    split("zero ra sp gp tp t0 t1 t2 s0 s1 a0 a1 a2 a3 a4 a5 " \
          "a6 a7 s2 s3 s4 s5 s6 s7 s8 s9 s10 s11 t3 t4 t5 t6", abi, " ")
    n = 0
}
function hex2dec(h,    i, d) {
    d = 0; h = tolower(h)
    for (i = 1; i <= length(h); i++) d = d * 16 + index("0123456789abcdef", substr(h, i, 1)) - 1
    return d
}
# Each cell is 28 characters wide; columns are separated by " | " and the
# header is underlined with "-", joined by "+" under each " | ".
function flush(    cols, i, c, r, line, rule) {
    if (n == 0) return
    cols = int((n + 7) / 8)
    line = "  "; rule = "  "
    for (c = 0; c < cols; c++) {
        line = line (c ? " | " : "") sprintf("%-8s %-8s %10s", "reg", "hex", "decimal")
        rule = rule (c ? "-+-" : "") "----------------------------"
    }
    print ""; print line; print rule
    for (i = 0; i < 8; i++) {
        line = "  "
        for (c = 0; c < cols; c++) {
            r = c * 8 + i
            if (r >= n) continue
            line = line (c ? " | " : "") sprintf("%-3s %-4s %s %10.0f", "x" r, abi[r + 1], v[r], hex2dec(v[r]))
        }
        print line
    }
    n = 0
}
/^ *x[0-9]+ = / { r = substr($1, 2) + 0; v[r] = $3; if (r + 1 > n) n = r + 1; next }
/\$finish called/ { next }
{ flush(); print }
END { flush() }

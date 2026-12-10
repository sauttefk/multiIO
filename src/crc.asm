; CRC-8 (Dallas/Maxim, polynomial 0x31 reflected), currently unused
; in: W = next byte, crc = running value; out: crc
CRC8            ;{
                xorwf   crc,f
                clrw
                btfsc   crc,0
                xorlw   0x5e
                btfsc   crc,1
                xorlw   0xbc
                btfsc   crc,2
                xorlw   0x61
                btfsc   crc,3
                xorlw   0xc2
                btfsc   crc,4
                xorlw   0x9d
                btfsc   crc,5
                xorlw   0x23
                btfsc   crc,6
                xorlw   0x46
                btfsc   crc,7
                xorlw   0x8c
                movwf   crc
                return
;}

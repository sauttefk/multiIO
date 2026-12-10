fPowerOff       ;{
; turns off all outputs (except alwaysOn)
                movfw   rxByte2
                xorlw   0xff            ; global power off
                bz      fPowerOff1
                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                skpz
                goto    parseRxE

fPowerOff1      clrf    outputLo
                clrf    outputHi
                scall   clearRam2
                goto    parseRxE
                ;}

fReset          ;{
                movfw   rxByte2
                xorlw   0xff            ; global reset
                bz      fReset1
                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                skpz
                goto    parseRxE

fReset1         longcall safeOutput
                goto    0x0000
                ;}

fPoll           ;{
; return ACK if we are polled
                movfw   rxByte2
                xorwf   deviceID,w      ; our deviceID
                bnz     parseRxE        ; no

                movlw   STARTBYTE       ; startByte
                pcall   putTx
                movlw   CMDACK          ; send ACK
                pcall   putTx
                movfw   deviceID        ; our deviceID
                pcall   putTx

                goto    parseRxE
                ;}

fOff            ;{
                movfw   rxByte1
                andlw   0xf0
                xorlw   CMDSOFF         ; dedicated output on our device
                bnz     fOff1
                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                bnz     parseRxE        ; not us
                movfw   rxByte1
                andlw   0x0f            ; get output number
                movwf   funcUber
                bsf     funcUber,4      ; use the output
                goto    fOff2

fOff1           movfw   rxByte2
                andlw   0x01
                skpz
                bsf     funcSemaphore,1 ; lights off global
                movfw   rxByte2
                andlw   0x02
                skpz
                bsf     funcSemaphore,2 ; blinds up global
                movfw   rxByte2
                andlw   0x04
                skpz
                bsf     funcSemaphore,4 ; window close global
                movfw   rxByte2
                andlw   0x08
                skpz
                bsf     funcSemaphore,6 ; awning close global

fOff2           bcf     funcUber,7      ; set off mode
                bsf     funcUber,6      ; set service mode
                longcall dispatch
                clrf    funcSemaphore
                clrf    funcUber        ; set non service mode
                goto    parseRxE
                ;}

fOn             ;{
                movfw   rxByte1
                andlw   0xf0
                xorlw   CMDSON          ; dedicated output on our device
                bnz     fOn1
                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                bnz     parseRxE        ; not us
                movfw   rxByte1
                andlw   0x0f            ; get output number
                movwf   funcUber
                bsf     funcUber,4      ; use the output
                goto    fOn2

fOn1            movfw   rxByte2
                andlw   0x01
                skpz
                bsf     funcSemaphore,0 ; lights on global
                movfw   rxByte2
                andlw   0x02
                skpz
                bsf     funcSemaphore,3 ; blinds down global
                movfw   rxByte2
                andlw   0x04
                skpz
                bsf     funcSemaphore,5 ; window open global
                movfw   rxByte2
                andlw   0x08
                skpz
                bsf     funcSemaphore,7 ; awning open global

fOn2            bsf     funcUber,7      ; set on mode
                bsf     funcUber,6      ; set service mode
                longcall dispatch
                clrf    funcSemaphore
                clrf    funcUber        ; set non service mode
                goto    parseRxE
                ;}

fRdTime         ;{
                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                bnz     parseRxE        ; not us

                movlw   STARTBYTE       ; startByte
                pcall   putTx
                movlw   CMDTGACK        ; send ACK
                pcall   putTx
                movfw   deviceID        ; send Device ID
                pcall   putTx
                movfw   time            ; send time
                pcall   putTx
                movfw   time+1          ; send time
                pcall   putTx
                movfw   time+2          ; send time
                pcall   putTx
                movfw   time+3          ; send time
                pcall   putTx
                movfw   time+4          ; send time
                pcall   putTx

                goto    parseRxE
                ;}

fWrTime         ;{
                movfw   rxByte2
                xorlw   0xff            ; global write time
                bz      fWrTime1

                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                bnz     fWrTime6        ; not us: skip the 5 time bytes

fWrTime1        pcall   getRx           ; receive time
                bz      fWrTime1
                movwf   time
fWrTime2        pcall   getRx           ; receive time
                bz      fWrTime2
                movwf   time+1
fWrTime3        pcall   getRx           ; receive time
                bz      fWrTime3
                movwf   time+2
fWrTime4        pcall   getRx           ; receive time
                bz      fWrTime4
                movwf   time+3
fWrTime5        pcall   getRx           ; receive time
                bz      fWrTime5
                movwf   time+4
                goto    parseRxE

fWrTime6        movlw   0x05
                movwf   skipRxCnt       ; 5 bytes to skip
                goto    parseRxE
                ;}

fRdConfig       ;{
; 00 0C ID blk -> 00 0D ID blk d0..d15 crc
                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                bz      fRdConfig1
                movlw   0x01            ; not us: skip block number
                movwf   skipRxCnt
                goto    parseRxE

fRdConfig1      pcall   getRxTO         ; block number
                bc      parseRxE        ; timeout
                andlw   0x0f
                movwf   cfgBlk
                ;}

sendCfgBlk      ;{
; send eeprom block cfgBlk: 00 0D ID blk d0..d15 crc
                movlw   STARTBYTE
                pcall   putTx
                movlw   CMDCGACK
                pcall   putTx
                clrf    crc
                movfw   deviceID
                pcall   putCrc
                movfw   cfgBlk
                pcall   putCrc
                swapf   cfgBlk,w        ; eeprom address = blk * 16
                movwf   cfgRxCnt
sendCfgBlk1     movfw   cfgRxCnt
                longcall eeRead
                banksel crc
                pcall   putCrc
                incf    cfgRxCnt,f
                movfw   cfgRxCnt
                andlw   0x0f
                bnz     sendCfgBlk1
                movfw   crc
                pcall   putTx
                goto    parseRxE

putCrc          movwf   temp2           ; send W and add it to crc (bank 0 selected)
                pcall   putTx
                movfw   temp2
                longcall CRC8
                return
                ;}

fWrConfig       ;{
; 00 0E ID blk d0..d15 crc -> 00 0D ID blk d0..d15 crc (block as stored)
; A block with a wrong crc is not written; the answer then shows the old content.
; While the table is active (eeprom byte 3 != 0) only block 0 with byte 3 = 0 is
; accepted: it stops the evaluation of the table until block 0 is written again
; with the real byte 3, so a half-written table is never evaluated.
; After a write all outputs are switched off and the function state is cleared,
; because timers of the old table do not fit the new one.
                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                bz      fWrConfig1
                movlw   CFGBLKSKIP      ; not us: skip block number, data and crc
                movwf   skipRxCnt
                goto    parseRxE

fWrConfig1      pcall   getRxTO         ; block number
                bc      parseRxE        ; timeout
                movwf   cfgBlk
                clrf    crc
                movfw   deviceID
                longcall CRC8
                movfw   cfgBlk
                longcall CRC8
                clrf    cfgRxCnt
fWrConfig2      pcall   getRxTO         ; 16 data bytes into cfgBuf
                bc      parseRxE
                movwf   temp2
                longcall CRC8
                movfw   cfgRxCnt
                addlw   low(cfgBuf)
                movwf   FSR
                bankisel cfgBuf
                movfw   temp2
                movwf   INDF
                incf    cfgRxCnt,f
                btfss   cfgRxCnt,4      ; 16 bytes received?
                goto    fWrConfig2
                pcall   getRxTO         ; crc
                bc      parseRxE
                xorwf   crc,w
                bnz     fWrConfig5      ; crc mismatch: write nothing
                movfw   cfgBlk
                andlw   0xf0
                bnz     parseRxE        ; no such block

                movlw   actionbase      ; table active (first mode byte != 0)?
                longcall eeRead
                banksel cfgBlk
                iorlw   0
                bz      fWrConfig2a     ; inactive: every block may be written
                movfw   cfgBlk          ; active: only block 0 with byte 3 = 0,
                bnz     fWrConfig5      ; which deactivates the table first;
                banksel cfgBuf          ; anything else is refused (answer shows
                movfw   cfgBuf+actionbase ; the unchanged block)
                banksel cfgBlk
                bnz     fWrConfig5

fWrConfig2a     clrf    cfgRxCnt
fWrConfig3      swapf   cfgBlk,w
                iorwf   cfgRxCnt,w      ; eeprom address
                movwf   temp3
                addlw   -3
                bnc     fWrConfig4      ; bytes 0..2 are protected
                movfw   cfgRxCnt
                addlw   low(cfgBuf)
                movwf   FSR
                bankisel cfgBuf
                movfw   INDF
                movwf   eeByte
                movfw   temp3
                longcall eeRead
                banksel eeByte
                xorwf   eeByte,w
                bz      fWrConfig4      ; unchanged: spare the eeprom
                movfw   temp3
                longcall eeWrite
                banksel cfgRxCnt
fWrConfig4      incf    cfgRxCnt,f
                btfss   cfgRxCnt,4
                goto    fWrConfig3

                clrf    outputLo        ; outputs off, function state cleared
                clrf    outputHi
                scall   clearRam2       ; (also clears cfgBuf, which is no longer needed)

fWrConfig5      movlw   0x0f
                andwf   cfgBlk,f
                goto    sendCfgBlk
                ;}

getRxTO         ;{
; wait for the next received byte, give up after RXTIMEOUT without one
; out: W = byte and C clear, or C set on timeout; bank 0 selected
                pcall   getRx
                bnz     getRxTO1
                movlw   RXTIMEOUT
                subwf   rxIdle,w        ; C set when rxIdle >= RXTIMEOUT
                bnc     getRxTO
                return
getRxTO1        clrc
                return
                ;}

fCOutput        ;{
                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                bnz     parseRxE        ; not us

                movfw   rxByte1
                andlw   0x0f
                longcall genBitmask      ; generate bitmask for output
                outputOff

                goto    parseRxE
                ;}

fSOutput        ;{
                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                bnz     parseRxE        ; not us

                movfw   rxByte1
                andlw   0x0f
                longcall genBitmask      ; generate bitmask for output
                outputOn

                goto    parseRxE
                ;}

fWrOutputs      ;{
                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                bnz     fWrOutputs3     ; not us

fWrOutputs1     pcall   getRx
                bz      fWrOutputs1
                movwf   outputLo
fWrOutputs2     pcall   getRx
                bz      fWrOutputs2
                movwf   outputHi
                goto    parseRxE

fWrOutputs3     pcall   getRx
                bz      fWrOutputs3
fWrOutputs4     pcall   getRx
                bz      fWrOutputs4

                goto    parseRxE
                ;}

fRdInput        ;{
                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                bnz     parseRxE        ; not us

                movlw   STARTBYTE       ; startByte
                pcall   putTx
                movlw   CMDIOANS        ; send answer
                pcall   putTx
                movfw   deviceID        ; send Device ID
                pcall   putTx

                movfw   rxByte1
                andlw   0x0f
                longcall genBitmask      ; generate bitmask for output

                movfw   iInputLo        ; check lo input
                andwf   bitmaskLo,w
                bnz     fRdInput1

                movfw   iInputHi        ; check hi input
                andwf   bitmaskHi,w
                bnz     fRdInput1

                clrw
                pcall   putTx
                clrw
                pcall   putTx
                goto    parseRxE

fRdInput1       movlw   0xff
                pcall   putTx
                movlw   0xff
                pcall   putTx
                goto    parseRxE
                ;}

fRdInputs       ;{
                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                bnz     parseRxE        ; not us

                movlw   STARTBYTE       ; startByte
                pcall   putTx
                movlw   CMDIOANS        ; send answer
                pcall   putTx
                movfw   deviceID        ; send Device ID
                pcall   putTx
                movfw   iInputLo        ; send Lo Input
                pcall   putTx
                movfw   iInputHi        ; send Hi Input
                pcall   putTx

                goto    parseRxE
                ;}

fRdOutput       ;{
                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                bnz     parseRxE        ; not us

                movlw   STARTBYTE       ; startByte
                pcall   putTx
                movlw   CMDIOANS        ; send answer
                pcall   putTx
                movfw   deviceID        ; send Device ID
                pcall   putTx

                movfw   rxByte1
                andlw   0x0f
                longcall genBitmask      ; generate bitmask for output

                movfw   outputLo        ; check lo output
                andwf   bitmaskLo,w
                bnz     fRdOutput1

                movfw   outputHi        ; check hi output
                andwf   bitmaskHi,w
                bnz     fRdOutput1

                clrw
                pcall   putTx
                clrw
                pcall   putTx
                goto    parseRxE

fRdOutput1      movlw   0xff
                pcall   putTx
                movlw   0xff
                pcall   putTx
                goto    parseRxE
                ;}

fRdOutputs      ;{
                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                bnz     parseRxE        ; not us

                movlw   STARTBYTE       ; startByte
                pcall   putTx
                movlw   CMDIOANS        ; send answer
                pcall   putTx
                movfw   deviceID        ; send Device ID
                pcall   putTx
                movfw   outputLo        ; send Lo Output
                pcall   putTx
                movfw   outputHi        ; send Hi Output
                pcall   putTx

                goto    parseRxE
                ;}
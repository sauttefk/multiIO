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

fReset1         longcall motorsOff      ; saved outputs: lights yes, motors no
                longcall safeOutput
                clrf    PCLATH          ; goto below carries only 11 address bits
                goto    0x0000
                ;}

fPoll           ;{
; return ACK if we are polled
                movfw   rxByte2
                xorwf   deviceID,w      ; our deviceID
                bnz     parseRxE        ; no

                pcall   putStart
                movlw   CMDACK          ; send ACK
                pcall   putTx
                movfw   deviceID        ; our deviceID
                pcall   putTx
                goto    txEndE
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

fOff1           movfw   rxByte1
                xorlw   CMDAOFF         ; only 0x5F is global; groups 0x50-0x5E
                bnz     parseRxE        ; are not implemented: ignore them
                movfw   rxByte2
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

fOn1            movfw   rxByte1
                xorlw   CMDAON          ; only 0x7F is global; groups 0x70-0x7E
                bnz     parseRxE        ; are not implemented: ignore them
                movfw   rxByte2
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

                pcall   putStart
                movlw   CMDTGACK        ; send ACK
                pcall   putTx
                movfw   deviceID        ; send Device ID
                pcall   putTx
                banksel cfgBuf          ; copy time consistently (the interrupt
                disableirq              ; increments it), then send the copy
                movfw   time
                movwf   cfgBuf
                movfw   time+1
                movwf   cfgBuf+1
                movfw   time+2
                movwf   cfgBuf+2
                movfw   time+3
                movwf   cfgBuf+3
                movfw   time+4
                movwf   cfgBuf+4
                enableirq
                movfw   cfgBuf
                pcall   putTx
                banksel cfgBuf
                movfw   cfgBuf+1
                pcall   putTx
                banksel cfgBuf
                movfw   cfgBuf+2
                pcall   putTx
                banksel cfgBuf
                movfw   cfgBuf+3
                pcall   putTx
                banksel cfgBuf
                movfw   cfgBuf+4
                pcall   putTx
                goto    txEndE
                ;}

fWrTime         ;{
; CMDTSET is ignored: `time` is a free-running ms counter that holds the
; absolute deadlines of all running functions. Moving it would stretch or
; cut short running motor times. The 5 time bytes and the crc are skipped.
                movlw   0x06
                movwf   skipRxCnt       ; 5 bytes and crc to skip
                goto    parseRxE
                ;}

fRdConfig       ;{
; 00 0C ID blk crc -> 00 0D ID blk d0..d15 crc
                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                bz      fRdConfig1
                movlw   0x02            ; not us: skip block number and crc
                movwf   skipRxCnt
                goto    parseRxE

fRdConfig1      pcall   getRxTO         ; block number
                bc      parseRxE        ; timeout
                andlw   0x0f
                movwf   cfgBlk
                pcall   rxCheck
                bc      parseRxE        ; broken or corrupted
                ;}

sendCfgBlk      ;{
; send eeprom block cfgBlk: 00 0D ID blk d0..d15 crc
                pcall   putStart        ; the frame crc is the block crc
                movlw   CMDCGACK
                pcall   putTx
                movfw   deviceID
                pcall   putTx
                movfw   cfgBlk
                pcall   putTx
                swapf   cfgBlk,w        ; eeprom address = blk * 16
                movwf   cfgRxCnt
sendCfgBlk1     movfw   cfgRxCnt
                longcall eeRead
                banksel cfgRxCnt
                pcall   putTx
                incf    cfgRxCnt,f
                movfw   cfgRxCnt
                andlw   0x0f
                bnz     sendCfgBlk1
txEndE          pcall   putEnd          ; end of an answer: frame crc
                goto    parseRxE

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
                movwf   cfgBlk          ; the frame crc runs over CMD, ID, blk, data
                clrf    cfgRxCnt
fWrConfig2      pcall   getRxTO         ; 16 data bytes into cfgBuf
                bc      parseRxE
                movwf   temp2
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
                tstf    crc             ; 0 over the whole frame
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

fWrConfig2a     longcall motorsOff      ; motors of the table being replaced off
                banksel cfgRxCnt
                clrf    cfgRxCnt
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

                longcall motorsOff      ; motors of the new table off, other outputs
                scall   clearRam2       ; stay; function state cleared (also cfgBuf)
                longcall restartTimers  ; lights that stay on get their on-time anew

fWrConfig5      movlw   0x0f
                andwf   cfgBlk,f
                goto    sendCfgBlk
                ;}

fStatus         ;{
; status frame 00 30 ID inLo inHi outLo outHi crc: with a good crc, ours
; confirms a send and the inputs update the door locks watching device ID
                pcall   getRxTO
                bc      parseRxE        ; frame broken off
                banksel doorInLo
                movwf   doorInLo
                pcall   getRxTO
                bc      parseRxE
                banksel doorInHi
                movwf   doorInHi
                pcall   getRxTO         ; outLo
                bc      parseRxE
                pcall   getRxTO         ; outHi
                bc      parseRxE
                pcall   rxCheck
                bc      parseRxE        ; corrupted: no confirm, door state kept
                pcall   txConfirm
                longcall doorStatus
                goto    parseRxE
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
getRxTO1        movwf   temp5           ; every payload byte goes into the frame crc
                banksel crc
                pcall   CRC8
                movfw   temp5
                clrc
                return

rxCheck         pcall   getRxTO         ; read the frame crc: C set when it is
                skpnc                   ; missing (timeout) or wrong
                return
                tstf    crc             ; over the whole frame the crc is 0
                skpz
                setc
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

fWrOutputs1     pcall   getRxTO
                bc      parseRxE        ; timeout: leave outputs unchanged
                movwf   temp2
                pcall   getRxTO
                bc      parseRxE
                movwf   temp3
                pcall   rxCheck
                bc      parseRxE        ; corrupted: leave outputs unchanged
                movfw   temp3
                movwf   outputHi
                movfw   temp2
                movwf   outputLo
                goto    parseRxE

fWrOutputs3     movlw   0x03
                movwf   skipRxCnt       ; not us: skip the 2 output bytes and crc
                goto    parseRxE
                ;}

fRdInput        ;{
                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                bnz     parseRxE        ; not us

                pcall   putStart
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
                goto    txEndE

fRdInput1       movlw   0xff
                pcall   putTx
                movlw   0xff
                pcall   putTx
                goto    txEndE
                ;}

fRdInputs       ;{
                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                bnz     parseRxE        ; not us

                pcall   putStart
                movlw   CMDIOANS        ; send answer
                pcall   putTx
                movfw   deviceID        ; send Device ID
                pcall   putTx
                movfw   iInputLo        ; send Lo Input
                pcall   putTx
                movfw   iInputHi        ; send Hi Input
                pcall   putTx
                goto    txEndE
                ;}

fRdOutput       ;{
                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                bnz     parseRxE        ; not us

                pcall   putStart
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
                goto    txEndE

fRdOutput1      movlw   0xff
                pcall   putTx
                movlw   0xff
                pcall   putTx
                goto    txEndE
                ;}

fRdOutputs      ;{
                movfw   rxByte2
                xorwf   deviceID,w      ; only this device
                bnz     parseRxE        ; not us

                pcall   putStart
                movlw   CMDIOANS        ; send answer
                pcall   putTx
                movfw   deviceID        ; send Device ID
                pcall   putTx
                movfw   outputLo        ; send Lo Output
                pcall   putTx
                movfw   outputHi        ; send Hi Output
                pcall   putTx
                goto    txEndE
                ;}
dispatch
; iterates through parameter table and checks for matching deviceIDs and inputs
                banksel paramPtr1
                movlw   actionbase      ; initialise variables
                movwf   paramPtr1
                movlw   low(functionRam)
                movwf   paramPtr2
                clrf    funcTypeInput
                clrf    funcDevID1
                clrf    funcDevID2

                btfsc   funcUber,6      ; test if in service mode
                clrf    rxInput         ; clear if in service mode

                                        ; loop start
dispatchLoop    movlw   prescale_Mode
                addwf   paramPtr1,w
                pcall   eeRead  
                banksel funcPrescMode
                movwf   funcPrescMode   ; function mode (low nibble), delay prescaler (high nibble)
                skpnz
                return                  ; exit if mode is zero (regular exit)

                pcall   numParameter    ; number of eeprom parameters
                movwf   temp1
                tstf    temp1           ; unknown mode (7, b, c, or X0): its length is
                skpnz                   ; unknown, so stop evaluating the table here
                return                  ; instead of looping on it forever

                bcf     funcUber,5      ; clear second input matched semaphore

                movlw   output
                addwf   paramPtr1,w
                pcall   eeRead  
                banksel funcOutBits
                movwf   funcOutBits     ; output byte (lower nibble output 1, upper nibble output 2)
                andlw   0x0f            ; get pointer to parameter ram of output 1
                movwf   paramPtr2
                rlf     paramPtr2,f
                addwf   paramPtr2,f
                rlf     paramPtr2,f
                movlw   low(functionRam)
                addwf   paramPtr2,f
                movfw   paramPtr2
                addlw   -0x6e
                bnc     dispatchLoop1
                movlw   0x32
                addwf   paramPtr2,f

dispatchLoop1   swapf   funcOutBits,w   ; get pointer to parameter ram of output 2
                andlw   0x0f
                movwf   paramPtr3
                rlf     paramPtr3,f
                addwf   paramPtr3,f
                rlf     paramPtr3,f
                movlw   low(functionRam)
                addwf   paramPtr3,f
                movfw   paramPtr3
                addlw   -0x6e
                bnc     dispatchLoop2
                movlw   0x32
                addwf   paramPtr3,f

dispatchLoop2   movfw   temp1           ; number of eeprom parameters
                xorlw   0x02
                bz      dispatchLoop5   ; already got 2 parameters

                btfsc   funcUber,6      ; test if in service mode
                goto    dispatchLoop4   ; we are in service mode => no device id parameters needed

                movlw   input           ; get input ports for later match
                addwf   paramPtr1,w
                pcall   eeRead  
                banksel funcTypeInput
                movwf   funcTypeInput   ; input port1 (low nibble), input port2 (high nibble)

                movlw   devID1
                addwf   paramPtr1,w
                pcall   eeRead  
                banksel funcDevID1
                movwf   funcDevID1      ; device ID 1
                xorwf   rxDevID,w
                bnz     dispatchLoop3   ; device ID 1 does not match; next test for device ID 2

                banksel funcTypeInput   ; device ID 1 matched
                movfw   funcTypeInput   ; input port1 (low nibble), input port2 (high nibble)
                xorwf   rxInput,w
                andlw   0x0f            ; check port1 (low nibble)
                bz      dispatchLoop4   ; port 1 matched

dispatchLoop3   movfw   temp1           ; number of eeprom parameters
                xorlw   0x06
                bnz     dispatchCont    ; no device ID2 parameter needed
                movfw   funcPrescMode
                andlw   0x0f
                xorlw   0x09            ; blinker: byte 5 is the off time T2,
                bz      dispatchCont    ; not a second device ID

                movlw   devID2
                addwf   paramPtr1,w
                pcall   eeRead  
                banksel funcDevID2
                movwf   funcDevID2      ; device ID 2
                xorwf   rxDevID,w
                bnz     dispatchCont    ; device ID 2 does not match; continue with next parameter set

                banksel funcTypeInput   ; device ID 2 matched
                swapf   funcTypeInput,w ; input port1 (low nibble), input port2 (high nibble)
                xorwf   rxInput,w
                andlw   0x0f
                bnz     dispatchCont    ; port 2 does not match

                bsf     funcUber,5      ; set second input matched semaphore

dispatchLoop4   movfw   temp1
                addlw   -0x05
                bnc     dispatchLoop5   ; less than 5 parameters needed

                movlw   delay
                addwf   paramPtr1,w
                pcall   eeRead  
                banksel funcDelay
                movwf   funcDelay       ; delay (value is prescaled)

dispatchLoop5   movfw   funcPrescMode
                andlw   0x0f
                tabj
                return                  ; mode 0 - exit
                goto    fPassThrough    ; mode 1 - passthrough
                goto    fAlwaysOff      ; mode 2 - always off
                goto    fAlwaysOn       ; mode 3 - always on
                goto    fToggle         ; mode 4 - toggle light
                goto    fToggleDual     ; mode 5 - light toggle dual outputs
                goto    fTwoStage       ; mode 6 - two stage light (output1: 1st stage output2 2nd stage)
                return                  ; mode 7 - nop
                goto    fTimerR         ; mode 8 - retriggerable timer
                goto    fBlinker        ; mode 9 - blinker
                goto    fDoor           ; mode a - door lock for a blind
                return                  ; mode b - nop
                return                  ; mode c - nop
                goto    fAwning         ; mode d - awning (output1: on/off output2: open/close)
                goto    fBlind          ; mode e - blind (output1: on/off output2: up/down)
                goto    fWindow         ; mode f - window (output1: open output2: close)

motorsOff       ;{
; Switch off the outputs of all blind, awning and window entries (modes d, e, f)
; of the action table in eeprom: motor power and direction must never come back
; on without the function that times them (after a reset, a power cycle or a
; table change). Lights and other outputs are left alone.
; uses: paramPtr1, funcPrescMode, funcOutBits, temp1, temp2
                banksel paramPtr1
                movlw   actionbase
                movwf   paramPtr1
motorsOff1      movfw   paramPtr1
                pcall   eeRead
                banksel funcPrescMode
                movwf   funcPrescMode
                tstf    funcPrescMode
                skpnz
                return                  ; end of table
                pcall   numParameter
                movwf   temp1
                tstf    temp1
                skpnz
                return                  ; unknown mode: the table ends here (as in dispatch)
                movfw   funcPrescMode
                andlw   0x0f
                addlw   -0x0d
                bnc     motorsOff2      ; not blind/awning/window
                movlw   output
                addwf   paramPtr1,w
                pcall   eeRead
                banksel funcOutBits
                movwf   funcOutBits
                pcall   genBitmask      ; output 1 (low nibble)
                outputOff
                swapf   funcOutBits,w
                pcall   genBitmask      ; output 2 (high nibble)
                outputOff
motorsOff2      movfw   temp1
                addwf   paramPtr1,f
                skpnc
                return                  ; ran past the end of the eeprom
                goto    motorsOff1
                ;}

restartTimers   ;{
; After a reset or a table change the function state is empty. Lights with a
; maximum on-time that are on get their full on-time again, so they still switch
; off by themselves: timer (mode 8), toggle and toggle dual with prescaler (4+, 5+).
; uses: paramPtr1, funcPrescMode, funcOutBits, funcDelay, funcNumParams,
;       funcTypeInput, temp1-5
                banksel paramPtr1
                movlw   actionbase
                movwf   paramPtr1
restartT1       movfw   paramPtr1
                pcall   eeRead
                banksel funcPrescMode
                movwf   funcPrescMode
                tstf    funcPrescMode
                skpnz
                return                  ; end of table
                pcall   numParameter
                movwf   funcNumParams
                tstf    funcNumParams
                skpnz
                return                  ; unknown mode: the table ends here
                movfw   funcPrescMode
                andlw   0x0f
                xorlw   0x08
                bz      restartT2       ; timer
                movfw   funcPrescMode
                andlw   0xf0
                bz      restartTN       ; no prescaler: no on-time
                movfw   funcPrescMode
                andlw   0x0f
                xorlw   0x04
                bz      restartT2       ; toggle with time
                movfw   funcPrescMode
                andlw   0x0f
                xorlw   0x05
                bnz     restartTN       ; other modes have no maximum on-time
restartT2       movlw   output
                addwf   paramPtr1,w
                pcall   eeRead
                banksel funcOutBits
                movwf   funcOutBits
                movlw   delay
                addwf   paramPtr1,w
                pcall   eeRead
                banksel funcDelay
                movwf   funcDelay
                movfw   funcOutBits
                pcall   restartOut      ; output 1
                movfw   funcPrescMode
                andlw   0x0f
                xorlw   0x05
                bnz     restartTN
                swapf   funcOutBits,w
                pcall   restartOut      ; toggle dual: output 2
restartTN       movfw   funcNumParams
                addwf   paramPtr1,f
                skpnc
                return                  ; ran past the end of the eeprom
                goto    restartT1

restartOut      andlw   0x0f            ; W = output number: if it is on, start
                movwf   funcTypeInput   ; its on-time from now
                pcall   genBitmask
                movfw   outputLo
                andwf   bitmaskLo,w
                bnz     restartOut1
                movfw   outputHi
                andwf   bitmaskHi,w
                skpnz
                return                  ; output is off
restartOut1     movfw   funcTypeInput
                pcall   funcRamPtr
                addlw   0x01            ; delay bytes follow the state byte
                pcall   genDelay
                banksel funcPrescMode
                return

funcRamPtr      movwf   temp3           ; W = output number -> W = its function ram
                clrc                    ; (low address, bank 2/3 via IRP), as in dispatch
                rlf     temp3,f
                addwf   temp3,f
                clrc
                rlf     temp3,f         ; 6 bytes per output
                movlw   low(functionRam)
                addwf   temp3,f
                movfw   temp3
                addlw   -0x6e           ; outputs 13..15 continue in functionRam2
                movlw   0x32
                skpnc
                addwf   temp3,f
                movfw   temp3
                return
                ;}

doorStatus      ;{
; A status frame of device rxByte2 came with inputs doorInLo/Hi: set the door
; flag of every door lock entry (mode a) that watches an input of that device.
; uses: paramPtr1, funcPrescMode, funcNumParams, funcOutBits, funcTypeInput, temp1-3
                banksel paramPtr1
                movlw   actionbase
                movwf   paramPtr1
doorSt1         movfw   paramPtr1
                pcall   eeRead
                banksel funcPrescMode
                movwf   funcPrescMode
                tstf    funcPrescMode
                skpnz
                return                  ; end of table
                pcall   numParameter
                movwf   funcNumParams
                tstf    funcNumParams
                skpnz
                return                  ; unknown mode: the table ends here
                movfw   funcPrescMode
                andlw   0x0f
                xorlw   0x0a
                bnz     doorStN         ; not a door lock
                movlw   devID1
                addwf   paramPtr1,w
                pcall   eeRead
                banksel rxByte2
                xorwf   rxByte2,w
                bnz     doorStN         ; another door device
                movlw   input
                addwf   paramPtr1,w
                pcall   eeRead
                banksel funcTypeInput
                movwf   funcTypeInput
                pcall   genBitmaskIn    ; bitmaskLo/Hi = bit of the door input
                banksel doorInLo
                movfw   doorInLo
                movwf   temp1
                movfw   doorInHi
                movwf   temp2
                banksel bitmaskLo
                movfw   bitmaskLo
                andwf   temp1,f
                movfw   bitmaskHi
                andwf   temp2,w
                iorwf   temp1,w         ; Z: input inactive
                movlw   0x00
                skpz
                movlw   0x01            ; input active
                btfsc   funcTypeInput,4 ; inverted: active means closed
                xorlw   0x01
                movwf   temp1           ; 1: door open
                movlw   output
                addwf   paramPtr1,w
                pcall   eeRead
                banksel funcOutBits
                movwf   funcOutBits
                swapf   funcOutBits,w   ; direction output of the blind
                andlw   0x0f            ; (its function ram holds the door flag)
                pcall   funcRamPtr
                movwf   FSR
                bankisel functionRam
                movfw   temp1
                movwf   INDF
                bcf     STATUS,IRP
                banksel paramPtr1
doorStN         movfw   funcNumParams
                addwf   paramPtr1,f
                skpnc
                return                  ; ran past the end of the eeprom
                goto    doorSt1

genBitmaskIn    movfw   funcTypeInput   ; bitmask of input (low nibble of funcTypeInput)
                andlw   0x0f
                goto    genBitmask
                ;}

dispatchCont    pcall   numParameter
                addwf   paramPtr1,f
                goto    dispatchLoop

numParameter    clrf    temp2
                movfw   funcPrescMode
                andlw   0xf0
                skpz
                bsf     temp2,4
                movfw   funcPrescMode
                andlw   0x0f
                iorwf   temp2,w
                tabj
                ;prescale not set
                retlw   0x00            ; mode 0 - exit
                retlw   0x04            ; mode 1 - passthrough
                retlw   0x02            ; mode 2 - always off
                retlw   0x02            ; mode 3 - always on
                retlw   0x04            ; mode 4 - toggle light
                retlw   0x04            ; mode 5 - light toggle dual outputs
                retlw   0x04            ; mode 6 - two stage light (output1: 1st stage output2 2nd stage)
                retlw   0x00            ; mode 7 - nop
                retlw   0x05            ; mode 8 - retriggerable timer
                retlw   0x06            ; mode 9 - blinker
                retlw   0x06            ; mode a - door lock for a blind
                retlw   0x00            ; mode b - nop
                retlw   0x00            ; mode c - nop
                retlw   0x06            ; mode d - awning (output1: on/off output2: open/close)
                retlw   0x06            ; mode e - blind (output1: on/off output2: up/down)
                retlw   0x06            ; mode f - window (output1: open output2: close)
                ;prescale set
                retlw   0x00            ; mode 0+ - exit
                retlw   0x04            ; mode 1+ - passthrough
                retlw   0x02            ; mode 2+ - always off
                retlw   0x02            ; mode 3+ - always on
                retlw   0x05            ; mode 4+ - toggle light
                retlw   0x05            ; mode 5+ - light toggle dual outputs
                retlw   0x05            ; mode 6+ - two stage light (output1: 1st stage output2 2nd stage)
                retlw   0x00            ; mode 7+ - nop
                retlw   0x05            ; mode 8+ - retriggerable timer
                retlw   0x06            ; mode 9+ - blinker
                retlw   0x06            ; mode a+ - door lock for a blind
                retlw   0x00            ; mode b+ - nop
                retlw   0x00            ; mode c+ - nop
                retlw   0x06            ; mode d+ - awning (output1: on/off output2: open/close)
                retlw   0x06            ; mode e+ - blind (output1: on/off output2: up/down)
                retlw   0x06            ; mode f+ - window (output1: open output2: close)
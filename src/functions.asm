fAlwaysOff      ;{
; keeps an output pin always off
; in:   funcOutBits
; out:  outputLo | outputHi
; mod:  bitmaskLo
; mod:  bitmaskHi
                movfw   funcOutBits     ; get output bit
                pcall   genBitmask      ; generate bitmask for output
                outputOff               ; switch output off
                goto    dispatchCont    ;}

fAlwaysOn       ;{
; keeps an output pin always off
; in:   funcOutBits
; out:  outputLo | outputHi
; mod:  bitmaskLo
; mod:  bitmaskHi
                movfw   funcOutBits     ; get output bit
                pcall   genBitmask      ; generate bitmask for output
                outputOn                ; switch output on
                goto    dispatchCont    ;}

fPassThrough    ;{
; a single output pin follows the state of the corresponding input
; in:   rxInput
; in:   funcOutBits
; out:  outputLo | outputHi
; mod:  bitmaskLo
; mod:  bitmaskHi
                btfsc   rxInput,4       ; check for pressed key (positive edge)
                goto    fPassThrough1

                btfss   rxInput,5       ; check for released key (negative edge)
                goto    dispatchCont

                movfw   funcOutBits     ; get output bit
                pcall   genBitmask      ; generate bitmask for output
                outputOff
                goto    dispatchCont

fPassThrough1   movfw   funcOutBits     ; get output bit
                pcall   genBitmask      ; generate bitmask for output
                outputOn
                goto    dispatchCont    ;}

fToggle         ;{
; toggles a single output pin when the corresponding key is pressed
; in:   rxInput
; in:   funcOutBits
; out:  outputLo | outputHi
; mod:  bitmaskLo
; mod:  bitmaskHi
                bankisel    functionRam

                btfss   funcUber,4      ; need to check the output bit?
                goto    fToggleS1       ; no

                movfw   funcUber
                xorwf   funcOutBits,w
                andlw   0x0f
                bnz     dispatchCont    ; not the output bit we searched for

                btfsc   funcUber,7      ; test for on/off mode
                goto    fToggleS3       ; lights on
                goto    fToggleS5       ; lights off

fToggleS1       btfsc   funcSemaphore,0 ; check for lights on
                goto    fToggleS3       ; light on

                btfsc   funcSemaphore,1 ; check for lights off
                goto    fToggleS5       ; light off

fToggleS2       btfss   rxInput,4       ; check for pressed key (positive edge)
                goto    fToggleS4       ; continue if no positive edge

                incf    paramPtr2,w
                pcall   clrDelay        ; clear delay timer

                movfw   funcOutBits     ; check for output status
                pcall   genBitmask
                pcall   checkOutput
                bnz     fToggleS5       ; output is currently on => turn output off

                movfw   funcPrescMode
                andlw   0xf0
                bz      fToggleS3       ; no timer mode

                incf    paramPtr2,w
                pcall   genDelay        ; set delay after which we turn off the output

fToggleS3       movfw   funcOutBits
                pcall   genBitmask
                outputOn                ; switch output on

                goto    dispatchCont

fToggleS4       incf    paramPtr2,w
                pcall   compareTime     ; on-time already elapsed
                bc      dispatchCont    ; no

                incf    paramPtr2,w
                pcall   chkDelay
                bz      dispatchCont    ; continue if delay timer already cleared

                movfw   paramPtr2
                movwf   FSR
                btfsc   INDF,7          ; test twoStage status if key is still pressed
                goto    dispatchCont    ; there is also a twoStageToggle running

fToggleS5       incf    paramPtr2,w
                pcall   clrDelay        ; clear delay timer

                movfw   funcOutBits
                pcall   genBitmask
                outputOff               ; switch output off

                goto    dispatchCont    ;}


fToggleDual     ;{
; toggles two output pins when the corresponding key is pressed (output 1 is master)
; in:   rxInput
; in:   funcOutBits (lower and upper nibble)
; out:  outputLo &/| outputHi
; mod:  bitmaskLo
; mod:  bitmaskHi
                bankisel    functionRam

                btfss   funcUber,4      ; need to check the output bit?
                goto    fToggleDual0    ; no

                movfw   funcOutBits
                xorwf   funcUber,w
                andlw   0x0f
                bz      fToggleDualA    ; one of our output bits we searched for

                swapf   funcOutBits,w
                xorwf   funcUber,w
                andlw   0x0f
                bnz     dispatchCont    ; not the output bit we searched for

fToggleDualA    btfsc   funcUber,7      ; test for on/off mode
                goto    fToggleDual3    ; lights on
                goto    fToggleDual1    ; lights off

fToggleDual0    btfsc   funcSemaphore,0 ; check for lights on
                goto    fToggleDual3

                btfsc   funcSemaphore,1 ; check for lights off
                goto    fToggleDual1

                btfss   rxInput,4       ; check for pressed key (positive edge)
                goto    fToggleDual4

                incf    paramPtr2,w
                pcall   clrDelay        ; clear delay timer
                incf    paramPtr3,w
                pcall   clrDelay        ; clear delay timer

                swapf   funcOutBits,w
                pcall   genBitmask      ; generate bitmask for output2
                pcall   checkOutput
                bz      fToggleDual2    ; output2 clear
                movfw   funcOutBits
                pcall   genBitmask      ; generate bitmask for output1
                pcall   checkOutput
                bz      fToggleDual2    ; output1 clear
fToggleDual1    movfw   funcOutBits
                pcall   genBitmask      ; generate bitmask for output1
                outputOff
                swapf   funcOutBits,w
                pcall   genBitmask      ; generate bitmask for output2
                outputOff
                goto    dispatchCont

fToggleDual2    movfw   funcPrescMode
                andlw   0xf0
                bz      fToggleDual3

                incf    paramPtr2,w
                pcall   genDelay
                incf    paramPtr3,w
                pcall   genDelay

fToggleDual3    movfw   funcOutBits
                pcall   genBitmask      ; generate bitmask for output1
                outputOn
                swapf   funcOutBits,w
                pcall   genBitmask      ; generate bitmask for output2
                outputOn
                goto    dispatchCont

fToggleDual4    incf    paramPtr2,w
                pcall   compareTime     ; time already elapsed
                bc      fToggleDual5    ; no

                incf    paramPtr2,w
                pcall   chkDelay
                bz      fToggleDual5    ; continue if delay timer already cleared

                incf    paramPtr2,w
                pcall   clrDelay        ; clear delay timer

                movfw   funcOutBits
                pcall   genBitmask
                outputOff               ; switch output off

fToggleDual5    incf    paramPtr3,w
                pcall   compareTime     ; time already elapsed
                bc      dispatchCont    ; no

                incf    paramPtr3,w
                pcall   chkDelay
                bz      dispatchCont    ; continue if delay timer already cleared

                incf    paramPtr3,w
                pcall   clrDelay        ; clear delay timer

                swapf   funcOutBits,w
                pcall   genBitmask
                outputOff               ; switch output off

                goto    dispatchCont    ;}


fTwoStage       ;{
; toggles first output on short keypress, when the first output toggles on and the
; key is held for a longer time the second output turns on
; in:   rxInput
; in:   funcOutBits (lower and upper nibble)
; out:  outputLo &/| outputHi
; mod:  bitmaskLo
; mod:  bitmaskHi
                bankisel    functionRam
                btfss   funcUber,4      ; need to check the output bit?
                goto    fTwoStage2      ; no

                movfw   funcOutBits
                xorwf   funcUber,w
                andlw   0x0f
                bz      fTwoStage1      ; one of our output bits we searched for

                swapf   funcOutBits,w
                xorwf   funcUber,w
                andlw   0x0f
                bnz     dispatchCont    ; not the output bit we searched for

fTwoStage1      btfsc   funcUber,7      ; test for on/off mode
                goto    fTwoStage6      ; lights on
                goto    fTwoStage7      ; lights off

fTwoStage2      btfsc   funcSemaphore,0 ; check for lights on
                goto    fTwoStage6

                btfsc   funcSemaphore,1 ; check for lights off
                goto    fTwoStage7

                btfsc   rxInput,4       ; check for pressed key (positive edge)
                goto    fTwoStage3

                btfss   rxInput,5       ; check for released key (negative edge)
                goto    fTwoStage5

                movfw   paramPtr2
                movwf   FSR
                bcf     INDF,7          ; clear flag 'positive edge received' on twoStage status
                incf    paramPtr2,w
                pcall   clrDelay        ; clear delay timer
                goto    dispatchCont

fTwoStage3      movfw   funcOutBits
                pcall   genBitmask      ; generate bitmask for output
                pcall   checkOutput     ; check if output already set
                bnz     fTwoStage4

                outputOn                ; switch output 1 on (gang 1)
                movfw   paramPtr2
                movwf   FSR
                bsf     INDF,7          ; set flag 'positive edge received' on twoStage status
                movlw   0x01            ; we use only the prescaler for this delay
                movwf   funcDelay
                incf    paramPtr2,w
                pcall   genDelay
                goto    dispatchCont

fTwoStage4      outputOff               ; switch output 1 off
                swapf   funcOutBits,w
                pcall   genBitmask
                outputOff               ; switch output 2 off
                goto    dispatchCont

fTwoStage5      movfw   paramPtr2
                movwf   FSR
                btfss   INDF,7          ; test twoStage status if key is still pressed
                goto    dispatchCont

                incf    paramPtr2,w
                pcall   compareTime
                bc      dispatchCont

                movfw   paramPtr2
                movwf   FSR
                bcf     INDF,7          ; clear flag 'positive edge received' on twoStage status
                incf    paramPtr2,w
                pcall   clrDelay        ; clear delay timer

                movfw   funcOutBits     ; check if output 1 is already set
                pcall   genBitmask
                pcall   checkOutput
                bz      dispatchCont    ; no

                swapf   funcOutBits,w
                pcall   genBitmask
                outputOn                ; switch output 2 on (gang 2)
                goto    dispatchCont

fTwoStage6      movfw   funcOutBits
                pcall   genBitmask      ; generate bitmask for output
                outputOn                ; switch output 1 on
                swapf   funcOutBits,w
                pcall   genBitmask
                outputOn                ; switch output 2 on
                incf    paramPtr2,w
                pcall   clrDelay        ; clear delay timer
                goto    dispatchCont

fTwoStage7      movfw   funcOutBits
                pcall   genBitmask      ; generate bitmask for output
                outputOff               ; switch output 1 off
                swapf   funcOutBits,w
                pcall   genBitmask
                outputOff               ; switch output 2 off
                incf    paramPtr2,w
                pcall   clrDelay        ; clear delay timer
                goto    dispatchCont    ;}


fTimerR         ;{
; retriggerable timer
; output is turned on until delay time has elapsed
; in:   rxDevID
; in:   rxInput
; in:   funcOutBits lower nibble
; out:  outputLo &/| outputHi
; mod:  bitmaskLo
; mod:  bitmaskHi
                bankisel    functionRam
                btfss   funcUber,4      ; need to check the output bit?
                goto    fTimerRa        ; no

                movfw   funcUber
                xorwf   funcOutBits,w
                andlw   0x0f
                bnz     dispatchCont    ; not the output bit we searched for

                btfsc   funcUber,7      ; test for on/off mode
                goto    fTimerR1        ; lights on
                goto    fTimerR0        ; lights off

fTimerRa        btfsc   funcSemaphore,0 ; check for lights on
                goto    fTimerR1

                btfsc   funcSemaphore,1 ; check for lights off
                goto    fTimerR0

                btfsc   rxInput,4       ; check for pressed key (positive edge)
                goto    fTimerR1

                incf    paramPtr2,w
                pcall   compareTime     ; time already elapsed
                bc      dispatchCont    ; no

                incf    paramPtr2,w
                pcall   chkDelay
                bz      dispatchCont    ; continue if delay timer already cleared

fTimerR0        movfw   funcOutBits
                pcall   genBitmask
                outputOff               ; switch output off

                incf    paramPtr2,w
                pcall   clrDelay        ; clear delay timer
                goto    dispatchCont

fTimerR1        incf    paramPtr2,w
                pcall   genDelay

                movfw   funcOutBits
                pcall   genBitmask
                outputOn                ; switch output on

                goto    dispatchCont    ;}

fBlinker            ;{
; blinker / inverted blinker
; toggles output with configurable frequency and duty cycle
; in:   rxDevID
; in:   rxInput
; in:   funcOutBits lower nibble
; in:   funcTypeInput bit 4 (inverted mode)
; out:  outputLo &/| outputHi
; mod:  bitmaskLo
; mod:  bitmaskHi

; 6.0ms cycle
; 0.5ms low
; 5.5ms high

                bankisel    functionRam
                movfw   paramPtr2
                movwf   FSR

                btfss   rxInput,4       ; check for pressed key (positive edge)
                goto    fBlinker1
                bsf     INDF,0
                goto    fBlinker3

fBlinker1:      btfss   rxInput,5       ; check for released key (negative edge)
                goto    fBlinker2
                clrf    INDF

                incf    paramPtr2,w
                pcall   clrDelay        ; clear delay timer

                btfsc   funcTypeInput,4 ; test for inverted mode
                goto    fBlinkerOn

fBlinkerOff:    movfw   funcOutBits
                pcall   genBitmask
                outputOff               ; switch output off
                goto    dispatchCont

fBlinkerOn:     movfw   funcOutBits
                pcall   genBitmask
                outputOn                ; switch output on
                goto    dispatchCont

fBlinker2:      btfss   INDF,0
                goto    dispatchCont

                incf    paramPtr2,w
                pcall   compareTime     ; time already elapsed
                bc      dispatchCont    ; no

                movfw   paramPtr2
                movwf   FSR
                btfsc   INDF,1
                goto    fBlinker4

fBlinker3:      bsf     INDF,1

                incf    paramPtr2,w
                pcall   genDelayF       ; set up delay T1

                goto    fBlinkerOn

fBlinker4:      bcf     INDF,1

                movlw   devID2          ; we use funcDevID2 as T2 low phase
                addwf   paramPtr1,w
                pcall   eeRead  
                banksel funcDelay
                movwf   funcDelay
                incf    paramPtr2,w
                pcall   genDelayF       ; set up delay T2

                goto    fBlinkerOff



fAwning         ;{
;        +-----+  T3        T3  +-----+
;        |     |------+  +------|     |
;  +---->| S01 |  O+  |  |  C+  | S11 |<----+
;  |     |full |----->|  |<-----|full |     |
;  |     |close|  C+  |  |  O+  |open |     |
;  |     |     |----->|  |<-----|     |     |
;  |     +-----+      |  |      +-----+     |
;  |                  v  v                  |
;  |              +----------+              |
;  |              |    S02   |              |
;  |              |protection|              |
;  |              | interval |              |
;  |              +----------+              |
;  |                    |                   |
;  |                    | T4                |
;  |                    v                   |
;  |                +------+                |
;  |            C+  | S00  |  O+            |
;  +----------------| stop |----------------+
;                   |      |
;                   +------+


                bankisel    functionRam
                btfss   funcUber,4      ; need to check the output bit?
                goto    fAwningA        ; no

                movfw   funcOutBits
                xorwf   funcUber,w
                andlw   0x0f
                bz      fAwningB        ; one of our output bits we searched for

                swapf   funcOutBits,w
                xorwf   funcUber,w
                andlw   0x0f
                bnz     dispatchCont    ; not the output bit we searched for

fAwningB        btfsc   funcUber,7      ; test for open/close mode
                goto    fAwningO        ; open awning
                goto    fAwningC        ; close awning

; states (functionRam byte at paramPtr2, delay in the following 5 bytes):
;   0 idle                      5 direction set, power on after 96 ms
;   1 running (T3)              2 power off, protection pause, then direction off
;   3 / 4 like 2, then start closing / opening
; Relay order: start = direction, 96 ms, power; stop = power, 160 ms, direction off.
fAwningA        btfsc   funcSemaphore,6 ; check for awning closing
                goto    fAwningC

                btfsc   funcSemaphore,7 ; check for awning opening
                goto    fAwningO

                movfw   paramPtr2
                movwf   FSR
                movfw   INDF
                bz      fAwningS00
                xorlw   0x01
                bz      fAwningS01
                movfw   INDF
                xorlw   0x05
                bz      fAwningS05
                movfw   INDF
                addlw   -0x02
                addlw   -0x03           ; C clear for states 2..4
                bnc     fAwningS02

                goto    fAwningStop     ; nothing matched

fAwningS00      btfss   rxInput,4       ; check for pressed key (positive edge)
                goto    dispatchCont
                movlw   0x03            ; first input key: close
                btfsc   funcUber,5      ; second input key matched: open
                movlw   0x04
                movwf   funcNumParams
                goto    fAwningGo

fAwningGo       movfw   paramPtr2       ; set direction funcNumParams (3 close, 4 open),
                movwf   FSR             ; power follows after 96 ms in state 5
                movlw   0x05
                movwf   INDF
                swapf   funcOutBits,w   ; generate bitmask for close/open (upper nibble)
                pcall   genBitmask
                btfss   funcNumParams,2
                goto    fAwningGo1
                outputOn                ; switch close/open on (open)
                goto    fAwningGo2
fAwningGo1      outputOff               ; switch close/open off (close)
fAwningGo2      movfw   funcPrescMode   ; 6 << (0+4) ms = 96 ms
                andlw   0x0f
                movwf   funcPrescMode
                movlw   0x06
                movwf   funcDelay
                incf    paramPtr2,w
                pcall   genDelay
                goto    dispatchCont

fAwningS05      btfsc   rxInput,4       ; check for pressed key (positive edge)
                goto    fAwningStop
                incf    paramPtr2,w
                pcall   compareTime     ; direction relay settled?
                bc      dispatchCont    ; not yet
                movfw   paramPtr2
                movwf   FSR
                movlw   0x01            ; next state S01 (running)
                movwf   INDF
                movfw   funcOutBits
                pcall   genBitmask      ; generate bitmask for power (lower nibble)
                outputOn                ; switch power on
fAwningT3       incf    paramPtr2,w
                pcall   genDelay        ; set up delay T3 (table values)
                goto    dispatchCont

fAwningS01      btfsc   rxInput,4       ; check for pressed key (positive edge)
                goto    fAwningStop

                incf    paramPtr2,w
                pcall   compareTime     ; check if delay T3 has elapsed
                bc      dispatchCont    ; not yet

fAwningStop     movlw   0x02            ; next state S02 (protection interval)
                movwf   funcNumParams
fAwningStop1    movfw   paramPtr2       ; enter with the next state in funcNumParams:
                movwf   FSR             ; 2 = idle afterwards, 3/4 = close/open afterwards
                movfw   funcNumParams
                movwf   INDF

                movfw   funcOutBits
                pcall   genBitmask      ; generate bitmask for power (lower nibble)
                outputOff               ; switch power off (direction stays until the
                                        ; protection pause has elapsed)
                movfw   funcPrescMode   ; set up prescaler
                andlw   0x0f
                iorlw   0x10
                movwf   funcPrescMode
                movlw   0x05            ; set up delay: 5 << (1+4) ms = 160 ms
                movwf   funcDelay
                incf    paramPtr2,w
                pcall   genDelay        ; set up delay T4
                goto    dispatchCont

fAwningS02      btfsc   rxInput,4       ; check for pressed key (positive edge)
                goto    fAwningStop
                btfss   rxInput,5       ; check for released key (negative edge)
                goto    fAwningS02a
                movfw   INDF            ; a release keeps a pending command (3/4)
                xorlw   0x02
                bz      fAwningStop
fAwningS02a

                incf    paramPtr2,w
                pcall   compareTime     ; check if delay T4 has elapsed
                bc      dispatchCont    ; not yet

                movfw   paramPtr2
                movwf   FSR
                movfw   INDF
                movwf   funcNumParams   ; 3/4: a close/open command is pending
                xorlw   0x03
                bz      fAwningGo       ; (sets the direction itself)
                movfw   funcNumParams
                xorlw   0x04
                bz      fAwningGo
                clrf    INDF            ; next state is S00 (idle)
                swapf   funcOutBits,w   ; generate bitmask for close/open (upper nibble)
                pcall   genBitmask
                outputOff               ; switch close/open off
                goto    dispatchCont

; close/open command (global 0x5F/0x7F bit 3, or 0x4Y/0x6Y for our output):
;   idle                     -> start in that direction
;   running/starting, same   -> ignored (no retrigger of T3)
;   running/starting, other  -> stop, protection pause, then start (state 3/4)
;   protection pause         -> start when it has elapsed (state 3/4)
fAwningC        movlw   0x03            ; close
                goto    fAwningCmd
fAwningO        movlw   0x04            ; open
fAwningCmd      movwf   funcNumParams
                movfw   paramPtr2
                movwf   FSR
                movfw   INDF
                bz      fAwningGo       ; idle
                xorlw   0x01
                bz      fAwningCmd0     ; running
                movfw   INDF
                xorlw   0x05
                bz      fAwningCmd0     ; starting
                movfw   INDF
                addlw   -0x05
                bc      fAwningStop1    ; unknown state: stop, then start
                goto    fAwningCmd2     ; protection pause (2..4)

fAwningCmd0     swapf   funcOutBits,w   ; running or starting: which direction?
                pcall   genBitmask
                movfw   outputLo
                andwf   bitmaskLo,w
                skpz
                goto    fAwningCmd1     ; open output on: opening
                movfw   outputHi
                andwf   bitmaskHi,w
                skpz
                goto    fAwningCmd1
                movlw   0x03            ; closing
                goto    fAwningCmd1a
fAwningCmd1     movlw   0x04            ; opening
fAwningCmd1a    xorwf   funcNumParams,w
                bnz     fAwningStop1    ; other direction: stop first
                goto    dispatchCont    ; same direction: no retrigger, T3 keeps running

fAwningCmd2     movfw   funcNumParams   ; start after the protection pause
                movwf   INDF
                goto    dispatchCont    ;}


fBlind          ;{
;        +-----+  U-        D-  +-----+
;        | S01 |------+  +------| S11 |
;  +---->|short|  D+  |  |  U+  |short|<----+
;  |     | up  |----->|  |<-----|down |     |
;  |     +-----+      |  |      +-----+     |
;  |        |         |  |         |        |
;  |        | T1      |  |      T1 |        |
;  |        v         |  |         v        |
;  |     +-----+  U-  |  |  D-  +-----+     |
;  |     | S02 |----->|  |<-----| S12 |     |
;  |     |short|  D+  |  |  U+  |short|     |
;  |     |stop |----->|  |<-----|stop |     |
;  |     +-----+      |  |      +-----+     |
;  |        |         |  |         |        |
;  |        | T2      |  |      T2 |        |
;  |        v         |  |         v        |
;  |     +-----+  T3  |  |  T3  +-----+     |
;  |     | S03 |----->|  |<-----| S13 |     |
;  |     |full |  D+  |  |  U+  |full |     |
;  |     | up  |----->|  |<-----|down |     |
;  |     +-----+      |  |      +-----+     |
;  |                  v  v                  |
;  |              +----------+              |
;  |              |    S04   |              |
;  |              |protection|              |
;  |              | interval |              |
;  |              +----------+              |
;  |                    |                   |
;  |                    | T4                |
;  |                    v                   |
;  |                +------+                |
;  |            U+  | S00  |  D+            |
;  +----------------| stop |----------------+
;                   |      |
;                   +------+

                bankisel    functionRam
                btfss   funcUber,4      ; need to check the output bit?
                goto    fBlindA         ; no

                movfw   funcOutBits
                xorwf   funcUber,w
                andlw   0x0f
                bz      fBlindB         ; one of our output bits we searched for

                swapf   funcOutBits,w
                xorwf   funcUber,w
                andlw   0x0f
                bnz     dispatchCont    ; not the output bit we searched for

fBlindB         btfsc   funcUber,7      ; test for down/up mode
                goto    fBlindDL        ; blinds down (unless a door is open)
                goto    fBlindU         ; blinds up

; states (in addition to the diagram):
;   5 key start: direction set, power after 96 ms, then S01
;   6 command start: direction set, power after 96 ms, then S03 (full run)
;   7 / 8 like S04, then command start up / down
; Relay order: start = direction, 96 ms, power; stop = power, 160 ms, direction off.
fBlindA         btfsc   funcSemaphore,2 ; check for blinds up
                goto    fBlindU

                btfsc   funcSemaphore,3 ; check for blinds down
                goto    fBlindDL

                movfw   paramPtr2
                movwf   FSR
                movfw   INDF
                addlw   -0x09
                bc      fBlindStop      ; unknown state
                movfw   INDF
                tabj
                goto    fBlindS00
                goto    fBlindS01
                goto    fBlindS02
                goto    fBlindS03
                goto    fBlindS04
                goto    fBlindS05
                goto    fBlindS06
                goto    fBlindS04       ; 7: pause, then up
                goto    fBlindS04       ; 8: pause, then down

fBlindS00       btfss   rxInput,4       ; check for pressed key (positive edge)
                goto    dispatchCont
                btfss   funcUber,5      ; down key from a central key device of
                goto    fBlindS00k      ; a door lock (its bytes 5, 6): ignored
                movfw   paramPtr3       ; like a bus command while the door is open
                movwf   FSR
                btfss   INDF,0
                goto    fBlindS00r      ; door closed
                incf    FSR,f
                movfw   INDF
                xorwf   rxDevID,w
                bz      dispatchCont    ; central key: ignored
                incf    FSR,f
                movfw   INDF
                xorwf   rxDevID,w
                bz      dispatchCont
fBlindS00r      movfw   paramPtr2
                movwf   FSR
fBlindS00k      movlw   0x05            ; next state S05 (direction set)
                movwf   INDF
                swapf   funcOutBits,w   ; generate bitmask for up/down (upper nibble)
                pcall   genBitmask
                btfsc   funcUber,5      ; second input key (down) matched?
                goto    fBlindS00a      ; yes: we move down
                outputOff               ; switch up/down off (up)
                goto    fBlindWait
fBlindS00a      outputOn                ; switch up/down on (down)
fBlindWait      movfw   funcPrescMode   ; 6 << (0+4) ms = 96 ms until power on
                andlw   0x0f
                movwf   funcPrescMode
                movlw   0x06
                movwf   funcDelay
                incf    paramPtr2,w
                pcall   genDelay
                goto    dispatchCont

fBlindS05       btfsc   rxInput,4       ; check for pressed key (positive edge)
                goto    fBlindStop
                btfsc   rxInput,5       ; check for released key (negative edge)
                goto    fBlindStop
                incf    paramPtr2,w
                pcall   compareTime     ; direction relay settled?
                bc      dispatchCont    ; not yet
                movfw   paramPtr2
                movwf   FSR
                movlw   0x01            ; next state S01
                movwf   INDF
                movfw   funcOutBits
                pcall   genBitmask      ; generate bitmask for power (lower nibble)
                outputOn                ; switch power on
                movfw   funcPrescMode   ; set up prescaler
                andlw   0x0f
                iorlw   0x70
                movwf   funcPrescMode
                movlw   0x01            ; set up delay
                movwf   funcDelay
                incf    paramPtr2,w
                pcall   genDelay        ; set up delay T1
                goto    dispatchCont

fBlindS06       btfsc   rxInput,4       ; check for pressed key (positive edge)
                goto    fBlindStop
                incf    paramPtr2,w
                pcall   compareTime     ; direction relay settled?
                bc      dispatchCont    ; not yet
                goto    fBlindS02a      ; power on, full run with T3

fBlindS01       btfsc   rxInput,4       ; check for pressed key (positive edge)
                goto    fBlindStop
                btfsc   rxInput,5       ; check for released key (negative edge)
                goto    fBlindStop

                incf    paramPtr2,w
                pcall   compareTime     ; check if delay T1 has elapsed
                bc      dispatchCont    ; not yet

                movfw   paramPtr2
                movwf   FSR
                movlw   0x02            ; next state S02
                movwf   INDF

                movfw   funcOutBits
                pcall   genBitmask      ; generate bitmask for power (lower nibble)
                outputOff               ; switch power off (direction stays)

                movfw   funcPrescMode   ; set up prescaler
                andlw   0x0f
                iorlw   0x50
                movwf   funcPrescMode
                movlw   0x01            ; set up delay
                movwf   funcDelay
                incf    paramPtr2,w
                pcall   genDelay        ; set up delay T2
                goto    dispatchCont

fBlindS02       btfsc   rxInput,4       ; check for pressed key (positive edge)
                goto    fBlindStop
                btfsc   rxInput,5       ; check for released key (negative edge)
                goto    fBlindStop

                incf    paramPtr2,w
                pcall   compareTime     ; check if delay T2 has elapsed
                bc      dispatchCont    ; not yet

fBlindS02a      movfw   paramPtr2
                movwf   FSR
                movlw   0x03            ; next state S03
                movwf   INDF

                movfw   funcOutBits
                pcall   genBitmask      ; generate bitmask for power (lower nibble)
                outputOn                ; switch power on

                incf    paramPtr2,w
                pcall   genDelay        ; set up delay T3 (table values)
                goto    dispatchCont

fBlindS03       btfsc   rxInput,4       ; check for pressed key (positive edge)
                goto    fBlindStop

                incf    paramPtr2,w
                pcall   compareTime     ; check if delay T3 has elapsed
                bc      dispatchCont    ; not yet

fBlindStop      movlw   0x04            ; next state S04 (protection interval)
                movwf   funcNumParams
fBlindStop1     movfw   paramPtr2       ; enter with the next state in funcNumParams:
                movwf   FSR             ; 4 = idle afterwards, 7/8 = up/down afterwards
                movfw   funcNumParams
                movwf   INDF

                movfw   funcOutBits
                pcall   genBitmask      ; generate bitmask for power (lower nibble)
                outputOff               ; switch power off (direction stays until the
                                        ; protection pause has elapsed)
                movfw   funcPrescMode   ; set up prescaler
                andlw   0x0f
                iorlw   0x10
                movwf   funcPrescMode
                movlw   0x05            ; set up delay: 5 << (1+4) ms = 160 ms
                movwf   funcDelay
                incf    paramPtr2,w
                pcall   genDelay        ; set up delay T4
                goto    dispatchCont

fBlindS04       btfsc   rxInput,4       ; check for pressed key (positive edge)
                goto    fBlindStop
                btfss   rxInput,5       ; check for released key (negative edge)
                goto    fBlindS04a
                movfw   INDF            ; a release keeps a pending command (7/8)
                xorlw   0x04
                bz      fBlindStop
fBlindS04a

                incf    paramPtr2,w
                pcall   compareTime     ; check if delay T4 has elapsed
                bc      dispatchCont    ; not yet

                movfw   paramPtr2
                movwf   FSR
                movfw   INDF
                movwf   funcNumParams   ; 7/8: an up/down command is pending
                xorlw   0x07
                bz      fBlindGo        ; (sets the direction itself)
                movfw   funcNumParams
                xorlw   0x08
                bz      fBlindGo
                clrf    INDF            ; next state is S00 (idle)
                swapf   funcOutBits,w   ; generate bitmask for up/down (upper nibble)
                pcall   genBitmask
                outputOff               ; switch up/down off
                goto    dispatchCont

; up/down command (global 0x5F/0x7F bit 1, or 0x4Y/0x6Y for our output):
;   idle                     -> start a full run in that direction
;   full run, same direction -> ignored (no retrigger of T3)
;   key tip run/start, same  -> continue as a full run (T3)
;   moving/starting, other   -> stop, protection pause, then start (state 7/8)
;   protection pause         -> start when it has elapsed (state 7/8)
fBlindDL        movfw   paramPtr3       ; bus command down: ignored while a door
                movwf   FSR             ; lock (mode a) reports the door open; the
                btfsc   INDF,0          ; flag lives in the function ram of the
                goto    dispatchCont    ; direction output (unused by the blind)
                goto    fBlindD

fBlindU         movlw   0x07            ; up
                goto    fBlindCmd
fBlindD         movlw   0x08            ; down
fBlindCmd       movwf   funcNumParams
                movfw   paramPtr2
                movwf   FSR
                movfw   INDF
                bz      fBlindGo        ; idle
                xorlw   0x04
                bz      fBlindCmd2      ; protection pause
                movfw   INDF
                addlw   -0x09
                bc      fBlindStop1     ; unknown state: stop, then start
                movfw   INDF
                addlw   -0x07
                bc      fBlindCmd2      ; protection pause with pending start

                swapf   funcOutBits,w   ; moving or starting: which direction?
                pcall   genBitmask
                movfw   outputLo
                andwf   bitmaskLo,w
                skpz
                goto    fBlindCmd1      ; up/down output on: down
                movfw   outputHi
                andwf   bitmaskHi,w
                skpz
                goto    fBlindCmd1
                movlw   0x07            ; up
                goto    fBlindCmd1a
fBlindCmd1      movlw   0x08            ; down
fBlindCmd1a     xorwf   funcNumParams,w
                bnz     fBlindStop1     ; other direction: stop first
                movfw   paramPtr2
                movwf   FSR
                movfw   INDF
                xorlw   0x05
                bz      fBlindCmd3      ; key start pending: make it a full run
                movfw   INDF
                xorlw   0x03
                bz      dispatchCont    ; full run: no retrigger, T3 keeps running
                movfw   INDF
                xorlw   0x06
                bz      dispatchCont    ; command start pending: nothing to do
                goto    fBlindS02a      ; key tip run/stop: continue as full run (T3)

fBlindCmd2      movfw   funcNumParams   ; start after the protection pause
                movwf   INDF
                goto    dispatchCont

fBlindCmd3      movlw   0x06
                movwf   INDF
                goto    dispatchCont

fBlindGo        movfw   paramPtr2       ; command start in direction funcNumParams
                movwf   FSR             ; (7 up, 8 down): state 6, power after 96 ms
                movlw   0x06
                movwf   INDF
                swapf   funcOutBits,w   ; generate bitmask for up/down (upper nibble)
                pcall   genBitmask
                btfss   funcNumParams,3
                goto    fBlindGo1
                outputOn                ; switch up/down on (down)
                goto    fBlindWait
fBlindGo1       outputOff               ; switch up/down off (up)
                goto    fBlindWait      ;}


fWindow         ;{
;        +-----+  U-        D-  +-----+
;        | S01 |------+  +------| S11 |
;  +---->|short|  D+  |  |  U+  |short|<----+
;  |     | up  |----->|  |<-----|down |     |
;  |     +-----+      |  |      +-----+     |
;  |        |         |  |         |        |
;  |        | T1      |  |      T1 |        |
;  |        v         |  |         v        |
;  |     +-----+  U-  |  |  D-  +-----+     |
;  |     | S02 |----->|  |<-----| S12 |     |
;  |     |short|  D+  |  |  U+  |short|     |
;  |     |stop |----->|  |<-----|stop |     |
;  |     +-----+      |  |      +-----+     |
;  |        |         |  |         |        |
;  |        | T2      |  |      T2 |        |
;  |        v         |  |         v        |
;  |     +-----+  T3  |  |  T3  +-----+     |
;  |     | S03 |----->|  |<-----| S13 |     |
;  |     |full |  D+  |  |  U+  |full |     |
;  |     | up  |----->|  |<-----|down |     |
;  |     +-----+      |  |      +-----+     |
;  |                  v  v                  |
;  |              +----------+              |
;  |              |    S04   |              |
;  |              |protection|              |
;  |              | interval |              |
;  |              +----------+              |
;  |                    |                   |
;  |                    | T4                |
;  |                    v                   |
;  |                +------+                |
;  |            U+  | S00  |  D+            |
;  +----------------| stop |----------------+
;                   |      |
;                   +------+

                bankisel    functionRam
                btfss   funcUber,4      ; need to check the output bit?
                goto    fWindowA        ; no

                movfw   funcOutBits
                xorwf   funcUber,w
                andlw   0x0f
                bz      fWindowB        ; one of our output bits we searched for

                swapf   funcOutBits,w
                xorwf   funcUber,w
                andlw   0x0f
                bnz     dispatchCont    ; not the output bit we searched for

fWindowB        btfsc   funcUber,7      ; test for open/close mode
                goto    fWindowO        ; windows open
                goto    fWindowC        ; windows close

fWindowA        btfsc   funcSemaphore,4 ; check for window close
                goto    fWindowC

                btfsc   funcSemaphore,5 ; check for windows open
                goto    fWindowO

                movfw   paramPtr2
                movwf   FSR
                tstf    INDF            ; test for state 00
                bz      fWindowS00

                movlw   0x01
                xorwf   INDF,w          ; test for state 01
                bz      fWindowS01

                movlw   0x11
                xorwf   INDF,w          ; test for state 11
                bz      fWindowS11

                movlw   0x02
                xorwf   INDF,w          ; test for state 02
                bz      fWindowS02

                movlw   0x12
                xorwf   INDF,w          ; test for state 12
                bz      fWindowS12

                movlw   0x03
                xorwf   INDF,w          ; test for state 03
                bz      fWindowS03

                movlw   0x04
                xorwf   INDF,w          ; test for state 04
                bz      fWindowS04

                goto    fWindowStop     ; nothing matched; set state 00

fWindowS00      btfss   rxInput,4       ; check for pressed key (positive edge)
                goto    dispatchCont

                movlw   0x04            ; we use only the prescaler for this delay
                movwf   funcDelay
                incf    paramPtr2,w
                pcall   genDelay        ; set up delay T1

                movfw   paramPtr2
                movwf   FSR

                btfss   funcUber,5      ; test if second input key (close) matched
                goto    fWindowS00a     ; no, we are opening

                movfw   funcOutBits
                pcall   genBitmask      ; generate bitmask open (lower nibble)
                outputOff               ; switch open off
                swapf   funcOutBits,w   ; generate bitmask close (upper nibble)
                pcall   genBitmask
                outputOn                ; switch close on

                movlw   0x01            ; next state S01
                movwf   INDF
                goto    dispatchCont

fWindowS00a     movfw   funcOutBits
                pcall   genBitmask      ; generate bitmask open (lower nibble)
                outputOn                ; switch open on
                swapf   funcOutBits,w   ; generate bitmask close (upper nibble)
                pcall   genBitmask
                outputOff               ; switch close off

                movlw   0x11            ; next state S11
                movwf   INDF
                goto    dispatchCont

fWindowS01      btfsc   rxInput,4       ; check for pressed key (positive edge)
                goto    fWindowStop
                btfsc   rxInput,5       ; check for released key (negative edge)
                goto    fWindowStop

                incf    paramPtr2,w
                pcall   compareTime     ; check if delay T1 has elapsed
                bc      dispatchCont    ; not yet

fWindowC        movfw   paramPtr2
                movwf   FSR
                movlw   0x02            ; next state S02
                movwf   INDF

                movfw   funcOutBits     ; generate bitmask open (lower nibble)
                pcall   genBitmask
                outputOff               ; switch open off

                swapf   funcOutBits,w   ; generate bitmask close (upper nibble)
                pcall   genBitmask
                outputOff               ; switch close off

                movlw   0x01            ; we use only the prescaler for this delay
                movwf   funcDelay
                incf    paramPtr2,w
                pcall   genDelay        ; set up delay T2
                goto    dispatchCont

fWindowS11      btfsc   rxInput,4       ; check for pressed key (positive edge)
                goto    fWindowStop
                btfsc   rxInput,5       ; check for released key (negative edge)
                goto    fWindowStop

                incf    paramPtr2,w
                pcall   compareTime     ; check if delay T1 has elapsed
                bc      dispatchCont    ; not yet

fWindowO        movfw   paramPtr2
                movwf   FSR
                movlw   0x12            ; next state S12
                movwf   INDF

                movfw   funcOutBits     ; generate bitmask open (lower nibble)
                pcall   genBitmask
                outputOff               ; switch open off

                swapf   funcOutBits,w   ; generate bitmask close (upper nibble)
                pcall   genBitmask
                outputOff               ; switch close off

                movlw   0x01            ; we use only the prescaler for this delay
                movwf   funcDelay
                incf    paramPtr2,w
                pcall   genDelay        ; set up delay T2
                goto    dispatchCont

fWindowS02      btfsc   rxInput,4       ; check for pressed key (positive edge)
                goto    fWindowStop
                btfsc   rxInput,5       ; check for released key (negative edge)
                goto    fWindowStop

                incf    paramPtr2,w
                pcall   compareTime     ; check if delay T2 has elapsed
                bc      dispatchCont    ; not yet

                movfw   paramPtr2
                movwf   FSR
                movlw   0x03            ; next state S03
                movwf   INDF

                swapf   funcOutBits,w   ; generate bitmask close (upper nibble)
                pcall   genBitmask
                outputOn                ; switch close on

                incf    paramPtr2,w
                pcall   genDelay        ; set up delay T3
                goto    dispatchCont

fWindowS12      btfsc   rxInput,4       ; check for pressed key (positive edge)
                goto    fWindowStop
                btfsc   rxInput,5       ; check for released key (negative edge)
                goto    fWindowStop

                incf    paramPtr2,w
                pcall   compareTime     ; check if delay T2 has elapsed
                bc      dispatchCont    ; not yet

                movfw   paramPtr2
                movwf   FSR
                movlw   0x03            ; next state S03
                movwf   INDF

                movfw   funcOutBits     ; generate bitmask open (lower nibble)
                pcall   genBitmask
                outputOn                ; switch open on

                incf    paramPtr2,w
                pcall   genDelay        ; set up delay T3
                goto    dispatchCont

fWindowS03      btfsc   rxInput,4       ; check for pressed key (positive edge)
                goto    fWindowStop

                incf    paramPtr2,w
                pcall   compareTime     ; check if delay T3 has elapsed
                bc      dispatchCont    ; not yet

fWindowStop     movfw   paramPtr2
                movwf   FSR
                movlw   0x04            ; next state S04 (protection interval)
                movwf   INDF

                movfw   funcOutBits
                pcall   genBitmask      ; generate bitmask for open
                outputOff               ; switch open off
                swapf   funcOutBits,w   ; generate bitmask for close
                pcall   genBitmask
                outputOff               ; switch close off

                movfw   funcPrescMode   ; fixed protection pause, independent of the
                andlw   0x0f            ; table prescaler: 5 << (1+4) ms = 160 ms
                iorlw   0x10
                movwf   funcPrescMode
                movlw   0x05
                movwf   funcDelay
                incf    paramPtr2,w
                pcall   genDelay        ; set up delay T4
                goto    dispatchCont

fWindowS04      btfsc   rxInput,4       ; check for pressed key (positive edge)
                goto    fWindowStop
                btfsc   rxInput,5       ; check for released key (negative edge)
                goto    fWindowStop

                incf    paramPtr2,w
                pcall   compareTime     ; check if delay T4 has elapsed
                bc      dispatchCont    ; not yet

                movfw   paramPtr2
                movwf   FSR
                clrf    INDF            ; next state is S00 (idle)
                goto    dispatchCont    ;}

fDoor           ;{
; door lock for a blind (mode a): prescale_Mode | output (as the blind's) |
; input (bit 4: input active means door closed) | device1 (door module) |
; central key device | second central key device (0: none).
; An edge of the door input sets the door flag in the function ram of the
; blind's direction output (byte 0); fBlind ignores bus commands "down" and
; down keys from the central key devices (bytes 1, 2) while it is set.
; Status frames of the door module set the flag as well (doorStatus).
                btfss   funcUber,6      ; service mode: keep the central key
                goto    fDoor1          ; devices in bytes 1, 2 (cleared by resets)
                movlw   devID2
                addwf   paramPtr1,w
                pcall   eeRead          ; byte 6 of the entry
                banksel funcDevID2
                movwf   funcDevID2
                incf    paramPtr3,w
                movwf   FSR
                bankisel    functionRam
                movfw   funcDelay       ; byte 5 of the entry
                movwf   INDF
                incf    FSR,f
                movfw   funcDevID2
                movwf   INDF
                bcf     STATUS,IRP
                goto    dispatchCont
fDoor1          btfsc   funcUber,5      ; matched through byte 6 (a central key
                goto    dispatchCont    ; device): no door edge
                movfw   paramPtr3
                movwf   FSR
                bankisel    functionRam
                movlw   0x00
                btfsc   rxInput,4       ; positive edge: input active
                movlw   0x01
                btfsc   funcTypeInput,4 ; inverted: active means closed
                xorlw   0x01
                movwf   INDF            ; 1: door open
                goto    dispatchCont
                ;}

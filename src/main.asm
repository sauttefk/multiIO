;******************************************************************************
; turn off crossing page boundary message
   ; ERRORLEVEL -306, -302

#define         revision    4
; Device ID can be overridden with -D device=0xXX
#ifndef device
#define         device      0x01
#endif
#define         bits89      8
#define         baudrate    .38400
;#define         baudrate    .115200

 ifdef  __DEBUG
    __CONFIG    0x03f4      ; debugger
    messg   "Debug mode"
 else
    __CONFIG    0x13c4      ; w/o debugger
 endif


#include        <p16f946.inc>

#include        "defines.asm"
#include        "variables.asm"
#include        "macros.asm"

;**********************************************************************
                org     0x000           ; processor reset vector
                nop                     ; required for the ICD
                lgoto   main            ; go to initialisation of program

;**************** Interrupt service routine **************************
                org     0x004           ; interrupt vector location
#include        "interrupt.asm"
                ;{
                org     0x0800          ; second page
main
                clrf    STATUS          ; ensure we are at bank0
                clrf    INTCON          ; ensure int reg is clear
                clrf    PIR1            ; clear peripheral irqs
                clrf    PIR2            ; ditto

                ; make sure all individual irqs are disabled
                movlw   PIE1            ; get address for peripheral irq enable
                movwf   FSR             ; set up FSR
                clrf    INDF            ; and clear irq enable flags

                movlw   PIE2            ; get address for second peripheral irq enable
                movwf   FSR             ; set up FSR
                clrf    INDF            ; and clear irq enable flags

                banksel OSCCON
                movlw   0x71            ; speed up to 8 MHz
                movwf   OSCCON

#if baudrate == .115200
		banksel OSCTUNE
;		movlw	.15		; increase speed by  15 = 8.889MHz for better baudrate accuracy
;		movlw	.14		; increase speed by  14 = 8.831MHz for better baudrate accuracy
;		movlw	.13		; increase speed by  13 = 8.768MHz for better baudrate accuracy
;		movlw	.12		; increase speed by  12 = 8.709MHz for better baudrate accuracy
;		movlw	.11		; increase speed by  11 = 8.650MHz for better baudrate accuracy
;		movlw	.10		; increase speed by  10 = 8.592MHz for better baudrate accuracy
;		movlw	.9		; increase speed by   9 = 8.529MHz for better baudrate accuracy
;		movlw	.8		; increase speed by   8 = 8.470MHz for better baudrate accuracy
;		movlw	.7		; increase speed by   7 = 8.414MHz for better baudrate accuracy
;		movlw	.6		; increase speed by   6 = 8.355MHz for better baudrate accuracy
;		movlw	.5		; increase speed by   5 = 8.293MHz for better baudrate accuracy
;		movlw	.4		; increase speed by   4 = 8.234MHz for better baudrate accuracy
;		movlw	.3		; increase speed by   3 = 8.175MHz for better baudrate accuracy
;		movlw	.2		; increase speed by   2 = 8.117MHz for better baudrate accuracy
;		movlw	.1		; increase speed by   1 = 8.054MHz for better baudrate accuracy
;		movlw	.0		; normal speed      0 = 7.994MHz
;		movlw	-.1		; reduce speed by  -1 = 7.946MHz for better baudrate accuracy
;		movlw	-.2		; reduce speed by - 2 = 7.887MHz for better baudrate accuracy
;		movlw	-.3		; reduce speed by  -3 = 7.824MHz for better baudrate accuracy
;		movlw	-.4		; reduce speed by  -4 = 7.766MHz for better baudrate accuracy
;		movlw	-.5		; reduce speed by  -5 = 7.708MHz for better baudrate accuracy
;		movlw	-.6		; reduce speed by  -6 = 7.650MHz for better baudrate accuracy
;		movlw	-.7		; reduce speed by  -7 = 7.587MHz for better baudrate accuracy
;		movlw	-.8		; reduce speed by  -8 = 7.528MHz for better baudrate accuracy
;		movlw	-.9		; reduce speed by  -9 = 7.473MHz for better baudrate accuracy
;		movlw	-.10		; reduce speed by -10 = 7.415MHz for better baudrate accuracy
		movlw	-.11		; reduce speed by -11 = 7.352MHz for better baudrate accuracy
;		movlw	-.12		; reduce speed by -12 = 7.294MHz for better baudrate accuracy
;		movlw	-.13		; reduce speed by -13 = 7.236MHz for better baudrate accuracy
;		movlw	-.14		; reduce speed by -14 = 7.178MHz for better baudrate accuracy
;		movlw	-.15		; reduce speed by -15 = 7.116MHz for better baudrate accuracy
;		movlw	-.16		; reduce speed by -16 = 7.058MHz for better baudrate accuracy
                movwf   OSCTUNE
#define         XTAL_FREQ   .7352000	; OSC freq in Hz
#else
#if baudrate == .57600
		banksel OSCTUNE
		movlw	.5		; increase speed by   5 = 8.293MHz for better baudrate accuracy
                movwf   OSCTUNE
#define         XTAL_FREQ   .8293000	; OSC freq in Hz
#else
		banksel OSCTUNE
		movlw	.0		; normal speed      0 = 7.994MHz (nominal 8.000MHz)
                movwf   OSCTUNE
#define         XTAL_FREQ   .8000000	; OSC freq in Hz
#endif
#endif
; TODO: Fix messg directive syntax
; messg   Selected CPU Frequency : XTAL_FREQ MHz
 #define rate	CALC_HIGH_BAUD(baudrate)
; TODO: Fix messg directive syntax
; messg   rate

                scall   initPorts
                scall   clearRam
                scall   initParams
                scall   initTimer0
;               scall   initTimer1
                scall   initTimer2
                scall   initUart
                scall   initPlvd
                scall   initStatus
                enableirq

                banksel funcUber
                bsf     funcUber,6      ; call function dispatcher in service mode
                longcall dispatch

parseRx
;               banksel PIR2
;               btfsc   PIR2,LVDIF      ; detect low voltage
;               goto    powerDown

parseRx0        movfw   skipRxCnt       ; check if we are still skipping payload of a frame
                bz      parseRx0a       ; (the interrupt routine discards it)
                movlw   SKIPTIMEOUT
                subwf   rxIdle,w
                bnc     parseRxX        ; still skipping: keep the main loop running
                clrf    skipRxCnt       ; sender went silent: stop skipping

parseRx0a       movfw   rxCount
                xorlw   0x00
                bnz     parseRx1

                pcall   getRx
                bz      parseRxX

                xorlw   STARTBYTE       ; check if byte0 == 0
                bnz     parseRx0        ; no start byte: discard it and stay idle
                clrf    crc             ; frame crc runs from CMD on
                incf    rxCount,f
                movfw   rxCount

parseRx1        xorlw   0x01
                bnz     parseRx2

                pcall   getRx
                bz      parseRxW

                movwf   rxByte1         ; store byte1
                tstf    rxByte1
                bz      parseRx0        ; another start byte: wait for byte1 again
                pcall   CRC8
                incf    rxCount,f
                movfw   rxCount

parseRx2        pcall   getRx
                bz      parseRxW

                movwf   rxByte2         ; store byte2
                pcall   CRC8

                movfw   rxByte1
                andlw   0xf0
                xorlw   CMDPEDGE        ; check for positive edge on input (0x1Y)
                bz      parseRx3        ; positive edge detected
                xorlw   CMDPEDGE|CMDNEDGE   ; check for negative edge on input (0x2Y)
                bnz     parseRx4        ; no negative edge detected

parseRx3        pcall   rxCheck         ; edge detected: only with a good crc
                bc      parseRxE
                pcall   txConfirm
                movfw   rxByte1
                movwf   rxInput
                movfw   rxByte2
                movwf   rxDevID
                clrf    funcSemaphore
;               clrf    funcService
                bcf     funcUber,6      ; set message dispatcher to non service mode
                longcall dispatch
                goto    parseRxE
                                        ; neither positive nor negative edge
parseRx4        movfw   rxByte1
                xorlw   CMDSTATUS       ; status frame: ours confirms a send,
                bnz     parseRx4a       ; the inputs feed door locks
                goto    fStatus

parseRx4a       movfw   rxByte1         ; frames with payload first: their
                xorlw   CMDTSET         ; handlers check the crc at the end
                bz      fWrTime

                movfw   rxByte1
                xorlw   CMDTGACK        ; check for read time answer
                bnz     parseRx5
                movlw   0x06
                movwf   skipRxCnt       ; 5 bytes and crc to skip
                goto    parseRxE

parseRx5        movfw   rxByte1
                xorlw   CMDCGACK        ; check for config dump of a device
                bnz     parseRx5a
                movlw   CFGBLKSKIP
                movwf   skipRxCnt       ; skip block number, data and crc
                goto    parseRxE

parseRx5a       movfw   rxByte1
                xorlw   CMDCGET         ; check for read config command
                bz      fRdConfig

                movfw   rxByte1
                xorlw   CMDCSET         ; check for write config command
                bz      fWrConfig

                movfw   rxByte1
                xorlw   CMDOWR          ; check for write outputs command
                bz      fWrOutputs

                movfw   rxByte1
                xorlw   CMDIOANS        ; check for read inputs/outputs answer
                bnz     parseRx6
                movlw   0x03
                movwf   skipRxCnt       ; 2 bytes and crc to skip
                goto    parseRxE

parseRx6        pcall   rxCheck         ; frames without payload: crc first;
                bc      parseRxE        ; a broken or corrupted one is ignored

                movfw   rxByte1
                xorlw   CMDOFF          ; check for power off command
                bz      fPowerOff

                movfw   rxByte1
                xorlw   CMDRESET        ; check for reset command
                bz      fReset

                movfw   rxByte1
                xorlw   CMDID           ; check for poll command
                bz      fPoll

                movfw   rxByte1
                xorlw   CMDTGET         ; check for read time command
                bz      fRdTime

                movfw   rxByte1
                xorlw   CMDIRD          ; check for read inputs command
                bz      fRdInputs

                movfw   rxByte1
                xorlw   CMDORD          ; check for read outputs command
                bz      fRdOutputs

                movfw   rxByte1
                andlw   0xf0
                xorlw   CMDI            ; read input Y on device ID
                bz      fRdInput

                movfw   rxByte1
                andlw   0xf0
                xorlw   CMDO            ; read output Y on device ID
                bz      fRdOutput

                movfw   rxByte1
                andlw   0xf0
                xorlw   CMDOC           ; clear output Y on device ID
                bz      fCOutput

                movfw   rxByte1
                andlw   0xf0
                xorlw   CMDOS           ; set output Y on device ID
                bz      fSOutput

                movfw   rxByte1
                andlw   0xe0
                xorlw   CMDSOFF         ; check for blinds up/windows close/lights off command
                bz      fOff

                movfw   rxByte1
                andlw   0xe0
                xorlw   CMDSON          ; check for blinds down/windows open/lights on command
                bz      fOn

parseRxE        clrf    rxCount
                goto    parseRxX

parseRxW        movlw   RXTIMEOUT       ; incomplete frame header and no byte waiting:
                subwf   rxIdle,w        ; drop it after a silent gap
                skpnc
                clrf    rxCount
parseRxX
                banksel funcUber
                bsf     funcUber,6      ; call function dispatcher in service mode
                longcall dispatch

mainLoop1       ;{
; Event frames (input edges) go out one at a time. Each waits for a silent bus
; (carrier sense, slot by device ID), and must come back unchanged as our own
; echo (parseRx3). Otherwise it is sent again after a random backoff.
                banksel txFrame
                tstf    txFrame
                bz      mainLoop1a
                movfw   txFrame         ; a status frame not sent yet waits for a
                xorlw   CMDSTATUS       ; long silence (STATSLOT): it must not hold
                bnz     txPending       ; back edges. With edges queued, put it back
                tstf    msgPhase        ; and send it after them (statRetry)
                bnz     statDefer
                tstf    msgNum
                bz      txPending
statDefer       clrf    txFrame
                banksel statRetry
                bsf     statRetry,0
                banksel txFrame
mainLoop1a      tstf    msgPhase
                bnz     genScan
                tstf    msgNum          ; check if there are messages in the ring buffer queue
                bz      statCheck       ; queue is empty

                movfw   msgGetPtr       ; positive edges: input & edge
                addlw   LOW(msgBuf)
                bankisel    msgBuf
                movwf   FSR
                movff   INDF,msgLo
                incf    FSR,F
                movff   INDF,msgHi
                incf    FSR,F
                movfw   INDF
                andwf   msgLo,F
                incf    FSR,F
                movfw   INDF
                andwf   msgHi,F
                movlw   0x01
                movwf   msgPhase
                movlw   0xff
                movwf   msgID           ; initialise bit counter

genScan         incf    msgID,F
                movfw   msgID
                xorlw   0x10
                bz      genPhaseEnd     ; all 16 bits checked
                rrf     msgHi,F
                rrf     msgLo,F
                bnc     genScan         ; no change in this bit: continue with the next

                movfw   msgID           ; found one: make it the pending frame
                btfss   msgPhase,1
                iorlw   CMDPEDGE
                btfsc   msgPhase,1
                iorlw   CMDNEDGE
                movwf   txFrame
                movlw   TXTRIES
                movwf   txTries
                movfw   deviceID
                andlw   TXSLOTS
                addlw   0x02            ; >= 2 ticks: at least 2 ms of silence
                movwf   txWait
                goto    mainLoop2

genPhaseEnd     btfsc   msgPhase,1
                goto    genNext
                movfw   msgGetPtr       ; negative edges: ~input & edge
                addlw   LOW(msgBuf)
                bankisel    msgBuf
                movwf   FSR
                comf    INDF,W
                movwf   msgLo
                incf    FSR,F
                comf    INDF,W
                movwf   msgHi
                incf    FSR,F
                movfw   INDF
                andwf   msgLo,F
                incf    FSR,F
                movfw   INDF
                andwf   msgHi,F
                movlw   0x02
                movwf   msgPhase
                movlw   0xff
                movwf   msgID
                goto    genScan

genNext         clrf    msgPhase        ; queue entry done
                movlw   0x04
                addwf   msgGetPtr,F     ; increment read pointer by 4
                movlw   (MSGBUFSIZE)-1  ; MSGBUFSIZE must be a power of 2
                andwf   msgGetPtr,F     ; mask read pointer to get easy wrap around
                movlw   -0x04
                addwf   msgNum,F        ; decrement number of bytes in ring buffer
                goto    mainLoop2

txPending       btfsc   txFrame,7
                goto    txEcho
                tstf    rxCount         ; a frame is being received
                bnz     mainLoop2
                tstf    skipRxCnt       ; payload of a frame still expected
                bnz     mainLoop2
                tstf    rxNum           ; received bytes not parsed yet
                bnz     mainLoop2
                tstf    txNum           ; an answer is still going out
                bnz     mainLoop2
                movfw   txWait          ; carrier sense: bus silent long enough?
                subwf   rxIdle,w
                bnc     mainLoop2
                movlw   RXTIMEOUT       ; not while receivers may just be dropping an
                subwf   rxIdle,w        ; incomplete frame: silence RXTIMEOUT..SKIPTIMEOUT
                bnc     txSend
                movlw   SKIPTIMEOUT
                subwf   rxIdle,w
                bnc     mainLoop2
txSend          btfss   PORTC,7         ; RX line low: a byte is starting right now
                goto    mainLoop2
                clrf    rxIdle          ; echo timeout counts from here
                bsf     txFrame,7
                pcall   putStart
                banksel txFrame
                movfw   txFrame
                andlw   0x7f
                pcall   putTx
                banksel deviceID
                movfw   deviceID
                pcall   putTx
                banksel txFrame
                movfw   txFrame
                xorlw   0x80|CMDSTATUS
                bnz     txSendE
                banksel iInputLo        ; status payload: what is sent is remembered
                movfw   iInputLo
                banksel statInLo
                movwf   statInLo
                pcall   putTx
                banksel iInputHi
                movfw   iInputHi
                banksel statInHi
                movwf   statInHi
                pcall   putTx
                banksel outputLo
                movfw   outputLo
                banksel statOutLo
                movwf   statOutLo
                pcall   putTx
                banksel outputHi
                movfw   outputHi
                banksel statOutHi
                movwf   statOutHi
                pcall   putTx
txSendE         pcall   putEnd          ; frame crc
                goto    mainLoop2

txEcho          tstf    txNum           ; still sending
                bnz     mainLoop2
                tstf    rxCount         ; received bytes not parsed yet:
                bnz     mainLoop2       ; the echo may still be among them
                tstf    rxNum
                bnz     mainLoop2
                movlw   ECHOTICKS       ; bus silent, but parseRx3 has not seen
                subwf   rxIdle,w        ; our frame: it was garbled
                bnc     mainLoop2
                bcf     txFrame,7
                decfsz  txTries,f
                goto    txBackoff
                clrf    txFrame         ; give up on this frame
                goto    mainLoop2

txBackoff       movfw   TMR0            ; random backoff
                xorwf   deviceID,w
                andlw   TXBACKOFF
                addlw   0x02
                movwf   txWait
                goto    mainLoop2

statCheck       banksel statRetry       ; a status frame put back for edges: send it
                btfsc   statRetry,0     ; (a periodic one is not regenerated by the
                goto    statDue         ; comparison below)
                banksel iInputLo        ; status frame due? On any change of inputs or
                movfw   iInputLo        ; outputs since the last one, and periodically
                movwf   temp1
                movfw   iInputHi
                movwf   temp2
                movfw   outputLo
                movwf   temp3
                movfw   outputHi
                movwf   temp4
                banksel statInLo
                movfw   temp1
                xorwf   statInLo,w
                bnz     statDue
                movfw   temp2
                xorwf   statInHi,w
                bnz     statDue
                movfw   temp3
                xorwf   statOutLo,w
                bnz     statDue
                movfw   temp4
                xorwf   statOutHi,w
                bnz     statDue
                movfw   statNext        ; periodic: time+1 - statNext >= 0 (mod 256)
                subwf   time+1,w
                andlw   0x80
                bnz     mainLoop2
statPer         movlw   STATPERIOD      ; keep the phase: stays staggered by ID
                addwf   statNext,f
                movfw   statNext        ; still due (bus busy for more than a period):
                subwf   time+1,w        ; skip the missed periods instead of sending
                andlw   0x80            ; them one after the other
                bz      statPer
statDue         banksel statRetry
                bcf     statRetry,0
                banksel txFrame
                movlw   CMDSTATUS
                movwf   txFrame
                movlw   TXTRIES
                movwf   txTries
                movfw   deviceID        ; silence before a status frame:
                andlw   0x0f            ; STATSLOT + 3 x (ID & 0x0f) ticks. After a
                movwf   txWait          ; central command all modules have one due:
                addwf   txWait,f        ; one slot each, they send one after the
                addwf   txWait,f        ; other in ID order. Slots are 3 ticks apart
                movlw   STATSLOT        ; (main loop latency); edges (2..5 ticks)
                addwf   txWait,f        ; go first
                ;}

mainLoop2       banksel skipRxCnt       ; parseRx works in bank 0
                goto    parseRx


txConfirm       movfw   rxByte2         ;{ our own frame came back unchanged
                xorwf   deviceID,w      ; (rxByte1, rxByte2): pending frame sent
                skpz
                return                  ; not from us
                movfw   txFrame
                xorlw   0x80            ; sent, echo awaited?
                xorwf   rxByte1,w
                skpnz
                clrf    txFrame
                return                  ;}

powerDown       disableirq
                bcf     PIR2,LVDIF      ; clear low voltage detection bit
                longcall safeOutput
                banksel WDTCON
                movlw   0x13
                movwf   WDTCON
                enableirq
endless         goto    parseRx         ;}


#include        "uberFunctions.asm"
#include        "serial.asm"
#include        "crc.asm"
 if $ > 0x1000
    error "code of page 1 exceeds 0x0FFF"
 endif

; page 2: function dispatcher, mode functions, helpers and eeprom routines.
; Code on other pages must reach these with longcall (or scall from page 3).
                org     0x1000
#include        "dispatch.asm"
#include        "functions.asm"
#include        "utils.asm"
#include        "eeprom.asm"
 if $ > 0x1800
    error "code of page 2 exceeds 0x17FF"
 endif
                org     0x1800          ; third page
#include        "init.asm"
#include        "parameter.asm"

;
;           PIC16CXX SPECIAL INSTRUCTION MNEMONICS
;
;     Name                Mnemonic       Equivalent       Status
;                                       Operation(s)
;Clear Carry                CLRC        BCF      3,0        -
;Clear Digit Carry          CLRDC       BCF      3,1        -
;Set Digit Carry            SETDC       BSF      3,1        -
;Clear Zero                 CLRZ        BCF      3,2        -
;Set Zero                   SETZ        BSF      3,2        -
;Skip on Carry              SKPC        BTFSS    3,0        -
;Skip on No Carry           SKPNC       BTFSC    3,0        -
;Skip on Digit Carry        SKPDC       BTFSS    3,1        -
;Skip on No Digit Carry     SKPNDC      BTFSC    3,1        -
;Skip on Zero               SKPZ        BTFSS    3,2        -
;Skip on Non Zero           SKPNZ       BTFSC    3,2        -
;Test File                  TSTF f      MOVF     f,1        Z
;Move File to W             MOVFW f     MOVF     f,0        Z
;Negate File                NEGF f,d    COMF     f,1
;                                       INCF     f,d        Z
;Add Carry to File          ADDCF f,d   BTFSC    3,0
;                                       INCF     f,d        Z
;Subtract Carry from File   SUBCF f,d   BTFSC    3,0
;                                       DECF     f,d        Z
;Add Digit Carry to File    ADDDCF f,d  BTFSC    3,1
;                                       INCF     f,d        Z
;Subtract Digit             SUBDCF f,d  BTFSC    3,1
;Carry from File                        DECF     f,d        Z
;Branch                     B k         GOTO     k          -
;Branch on Carry            BC k        BTFSC    3,0
;                                       GOTO     k          -
;Branch on No Carry         BNC k       BTFSS    3,0
;                                       GOTO     k          -
;Branch on Digit Carry      BDC k       BTFSC    3,1
;                                       GOTO     k          -
;Branch on No Digit Carry   BNDC k      BTFSS    3,1
;                                       GOTO     k          -
;Branch on Zero             BZ k        BTFSC    3,2
;                                       GOTO     k          -
;Branch on Non Zero         BNZ k       BTFSS    3,2
;                                       GOTO     k          -
;Call across page boundary  LCALL k     BCF 3,5 or BSF 3,5
;                                       BCF 3,6 or BSF 3,6
;                                       CALL     k
                end

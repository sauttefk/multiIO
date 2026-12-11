putStart        ;{
; A frame is putStart, putTx for each byte from CMD on, putEnd. The frame crc
; (CRC8 Dallas/Maxim over CMD..last byte) is kept in txCrc and sent by putEnd.
                banksel txCrc
                clrf    txCrc
                movlw   STARTBYTE
                goto    putRaw

putEnd          banksel txCrc
                movfw   txCrc
                goto    putRaw

putTx           movwf   temp1
                banksel txCrc
                xorwf   txCrc,f
                clrw
                btfsc   txCrc,0
                xorlw   0x5e
                btfsc   txCrc,1
                xorlw   0xbc
                btfsc   txCrc,2
                xorlw   0x61
                btfsc   txCrc,3
                xorlw   0xc2
                btfsc   txCrc,4
                xorlw   0x9d
                btfsc   txCrc,5
                xorlw   0x23
                btfsc   txCrc,6
                xorlw   0x46
                btfsc   txCrc,7
                xorlw   0x8c
                movwf   txCrc
                movfw   temp1

putRaw          movwf   temp1           ; temporarily save the char to be sent
                banksel txNum
putTx1          movfw   txNum
                xorlw   BUFSIZE         ; check if there is free space in the ringbuffer
                bz      putTx1          ; wait for free space

                movfw   txPutPtr        ; current write pointer
                addlw   LOW(txBuf)      ; base address of tx buffer
                movwf   FSR             ; set FSR to current write position
                bankisel    txBuf
                movff   temp1,INDF      ; store char into ringbuffer
                incf    txPutPtr,f      ; increment write pointer
                movlw   (BUFSIZE)-1     ; BUFSIZE must be to the power of 2
                andwf   txPutPtr,f      ; mask write pointer to get easy wrap around
                incf    txNum,f         ; increment number of bytes in ringbuffer
                movlw   PIE1            ; get address for peripheral irq
                movwf   FSR             ; setup fsr
                bsf     INDF,TXIE       ; and enable tx irq
                return  ;}


getRx           ;{
                disableirq
                banksel rxNum
                movfw   rxNum           ; check if there is a character in the ringbuffer
                bz      getRx1

                movfw   rxGetPtr        ; current read pointer
                addlw   LOW(rxBuf)      ; base address of rx buffer
                movwf   FSR             ; set FSR to current read position
                bankisel    rxBuf
                incf    rxGetPtr,f      ; increment read pointer
                movlw   (BUFSIZE)-1     ; BUFSIZE must be to the power of 2
                andwf   rxGetPtr,f      ; mask read pointer to get easy wrap around
                movfw   INDF            ; get char from ringbuffer
                decf    rxNum,f         ; decrement number of bytes in ringbuffer
                enableirq
                clrz                    ; clear zero flag
                return

getRx1          enableirq
                setz                    ; set zero flag
                return  ;}

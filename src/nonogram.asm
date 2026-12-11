; ============================================================================
; NONOGRAM - Videoton TV-Computer, gépi kódú változat
; Az eredeti BASIC játék: (C) 2022 Kiss Károly (KKS2003)
;
; A program ROM-hívás nélkül fut: saját megszakításkezelő (billentyűzet,
; hang, időmérés), saját betűkészlet, saját grafikai rutinok.
; Képernyő: 4 színű grafikus mód (256 x 240), a videómemória a 2. lapon.
; ============================================================================
            device NOSLOT64K

BASIC_TEXT  equ 19EFh
VRAM        equ 8000h
PAGING      equ 50h             ; U0, U1, VID, SYS
STACK_TOP   equ 19E0h

; ---- változók a 0. lapon (a BASIC/OS területén, amit nem használunk) --------
VARS        equ 0100h
SOL         equ 0200h           ; a megoldás: [y*16+x] = 0/1
ST          equ 0300h           ; a játékos rácsa: 0 üres, 1 kitöltött, 2 X
UNDOBUF     equ 0400h           ; 256 x 3 bájt (x, y, előző érték)
RCLUE       equ 0700h           ; sorok segítő számai: [y*8+j]
CCLUE       equ 0780h           ; oszlopok segítő számai: [x*8+j]
RCNT        equ 0800h           ; [y] = a sor számainak darabszáma
CCNT        equ 0810h
RDONE       equ 0820h           ; [y] = 1, ha a sor kész
CDONE       equ 0830h
COLX        equ 0840h           ; [x] = a cella bal szélső belső képpontja
ROWY        equ 0850h           ; [y] = a cella legfelső belső sora
RUNBUF      equ 0860h           ; a futamok (8 bájt) a sorellenőrzéshez
STRBUF      equ 0870h           ; szövegpuffer (64 bájt)
NUMBUF      equ 08B0h           ; a num_str puffere (8 bájt)
VARS_END    equ 08C0h
T11H        equ 0C00h           ; a betűrajzoló maszktáblái (256 + 256 bájt)
T11L        equ 0D00h
SCRBUF      equ 0900h           ; a futószöveg 1 bit/képpont puffere (10 x 30 bájt)

; ---- színek -------------------------------------------------------------------
C_BG        equ 0
C_BLUE      equ 1
C_YEL       equ 2
C_WHITE     equ 3

; ---- billentyűk: (mátrixsor, bitmaszk) ---------------------------------------
            macro KEYTEST row, mask
            ld a,(KNEW+row)
            and mask
            endm
            macro KEYHELD row, mask
            ld a,(KB+row)
            and mask
            endm

; ============================================================================
; .cas fejléc és BASIC indítósor
; ============================================================================
            org BASIC_TEXT - 16 - 128
CAS_TOTAL   equ 16 + (prog_end - basic)
CAS_BLOCKS  equ (CAS_TOTAL + 127) / 128
cas_hdr:    db 11h, 00h
            dw CAS_BLOCKS
            dw CAS_TOTAL - (CAS_BLOCKS - 1) * 128
            ds 128 - 6, 0
prg_hdr:    db 00h, 01h
            dw prog_end - basic
            db 0FFh                 ; autorun
            ds 10, 0
            db 00h

basic:
            assert basic == BASIC_TEXT
line1:      db line2 - line1
            dw 1
            db 0FEh, " NONOGRAM (C) 2022 KKS2003", 0FFh
line2:      db line_end - line2
            dw 2
            db 'X', 9Ah, "USR", 96h
            db '0' + (start / 10000) % 10
            db '0' + (start / 1000) % 10
            db '0' + (start / 100) % 10
            db '0' + (start / 10) % 10
            db '0' + start % 10
            db 95h, 0FFh
line_end:   db 00h
            ds 32, 0

; ============================================================================
; indítás: a gép átvétele
; ============================================================================
start:      di
            ld sp,STACK_TOP
            ld a,PAGING
            ld (3),a
            out (2),a
            ld hl,VARS              ; a változók törlése
            ld de,VARS+1
            ld bc,VARS_END-VARS-1
            ld (hl),0
            ldir
            ld a,(0B11h)            ; a 03h, 05h, 06h port tükrei: a nem
            and 0C0h                ; hozzánk tartozó bitek megmaradnak
            ld (m03),a
            ld a,(0B12h)
            and 0C0h
            ld (m05),a
            ld a,(0B13h)
            and 80h
            or 01h                  ; 4 színű mód
            ld (m06),a
            out (6),a
            call snd_off
            ld a,0C3h               ; saját megszakításkezelő
            ld (38h),a
            ld hl,isr
            ld (39h),hl
            ld hl,1234h
            ld (seed),hl
            call make_t11
            ld a,0FFh
            ld (thumb_dirty),a
            im 1
            out (7),a
            ei
            call intro
menu_again: call menu
            jr menu_again

; ============================================================================
; megszakítás: képenként egyszer (CRTC cursor)
; ============================================================================
isr:        push af
            push bc
            push de
            push hl
            out (7),a               ; nyugtázás
            ld hl,(frames)
            inc hl
            ld (frames),hl
            ld a,(timer_on)
            or a
            jr z,.not
            ld a,(tick50)
            inc a
            cp 50
            jr c,.t1
            ld hl,(seconds)
            inc hl
            ld (seconds),hl
            xor a
.t1:        ld (tick50),a
.not:       ; billentyűzet: KB[sor] = 1, ha le van nyomva
            ld hl,KB
            ld a,(m03)
            ld c,a
            ld b,0
.kb:        ld a,c
            or b
            out (3),a
            in a,(58h)
            cpl
            ld (hl),a
            inc hl
            inc b
            ld a,b
            cp 10
            jr c,.kb
            call snd_tick
            pop hl
            pop de
            pop bc
            pop af
            ei
            ret

; A = TV-sor (0..239): a CRTC „cursor” megszakítás helye (a sor 63. bájtja).
; A képkockánkénti munka a megszakítás után indul, így ami a megszakítás
; sora fölött van, azt a sugár csak egy majdnem teljes kép múlva éri el.
; Menü/játék: a 40. sor (a 29..38. sori futószöveg alatt); intro: a 104.
set_irq:    di
            ld c,a
            and 3
            ld b,a                  ; R10 = R11 = TV-sor a karaktersoron belül
            ld a,10
            out (70h),a
            ld a,b
            out (71h),a
            ld a,11
            out (70h),a
            ld a,b
            out (71h),a
            ld a,c                  ; a karaktersor * 64 + 63
            and 0FCh
            ld l,a
            ld h,0
            add hl,hl
            add hl,hl
            add hl,hl
            add hl,hl
            ld a,l
            or 63
            ld l,a
            ld a,14
            out (70h),a
            ld a,h
            out (71h),a
            ld a,15
            out (70h),a
            ld a,l
            out (71h),a
            ei
            ret

; ============================================================================
; hang
; ============================================================================
; DE = PITCH: a hangmagasság beállítása, a hang bekapcsolása
tone_pitch: push bc
            ld a,e
            out (4),a
            ld a,d
            and 0Fh
            or 10h
            ld b,a
            ld a,(m05)
            or b
            out (5),a
            pop bc
            ret
; A = hangerő 0..15
tone_vol:   push bc
            add a,a
            add a,a
            and 3Ch
            ld b,a
            ld a,(m06)
            or b
            out (6),a
            pop bc
            ret
snd_off:    ld a,(m05)
            out (5),a
            ld a,(m06)
            out (6),a
            ret

; a lejátszó (a megszakításból): hangsorozat, minden hang 9 lépéses
; lecsengéssel (mint a BASIC-ben: VOLUME 15,14,13,11,9,7,5,3,1)
snd_tick:   ld a,(snd_on)
            or a
            ret z
            ld a,(env_pos)
            or a
            jr nz,.cont
            ld hl,(seq_ptr)
.next:      ld e,(hl)
            inc hl
            ld d,(hl)
            inc hl
            ld a,d
            cp 0FFh
            jr nz,.note
            ld a,e
            cp 0FFh                 ; FFFFh: ismétlés az elejéről
            jr nz,.stop
            ld hl,(seq_start)
            jr .next
.stop:      xor a                   ; FFFEh: vége
            ld (snd_on),a
            jp snd_off
.note:      ld (seq_ptr),hl
            call tone_pitch
.cont:      ld a,(env_pos)
            cp 9
            jr c,.env
            xor a                   ; a hangok közti szünet (snd_gap)
            call tone_vol
            jr .adv
.env:       ld e,a
            ld d,0
            ld hl,ENVTAB
            add hl,de
            ld a,(hl)
            call tone_vol
.adv:       ld a,(snd_gap)
            add a,9
            ld e,a
            ld a,(env_pos)
            inc a
            cp e
            jr c,.s
            xor a
.s:         ld (env_pos),a
            ret
ENVTAB:     db 15,14,13,11,9,7,5,3,1

; HL = hangsorozat: elindítás (hangonként 9 kép = BASIC DURATION 2 x 9)
play_seq:   xor a
; A = szünet a hangok között (kép)
play_seq_g: ld (snd_gap),a
            di
            ld (seq_ptr),hl
            ld (seq_start),hl
            xor a
            ld (env_pos),a
            inc a
            ld (snd_on),a
            ei
            ret
snd_stop:   di
            xor a
            ld (snd_on),a
            call snd_off
            ei
            ret
; vár, amíg a sorozat szól
wait_seq:   halt
            ld a,(snd_on)
            or a
            jr nz,wait_seq
            ret

SEQ_WIN:    dw 3948,3971,4022,4003,4013,4034,0FFFEh
SEQ_H:      dw 3677,0FFFEh
SEQ_PING:   dw 4040,0FFFEh
SEQ_J:      dw 3258,0FFFEh

; ============================================================================
; billentyűzet
; ============================================================================
; KNEW = az azóta lenyomott gombok; KB = a lenyomva tartottak
poll_keys:  ld hl,KB
            ld de,KOLD
            ld bc,KNEW
            ld a,10
.l:         push af
            ld a,(de)
            cpl
            and (hl)
            ld (bc),a
            ld a,(hl)
            ld (de),a
            inc hl
            inc de
            inc bc
            pop af
            dec a
            jr nz,.l
            ret

; vár, amíg minden gombot elengednek
wait_release:
            halt
            ld hl,KB
            ld b,10
            xor a
.l:         or (hl)
            inc hl
            djnz .l
            jr nz,wait_release
            call poll_keys
            ret

; irányok: A = b0 fel, b1 le, b2 balra, b3 jobbra (lenyomva tartva)
read_dirs:  ld c,0
            ld a,(KB+8)
            ld b,a
            ld a,(KB+9)
            or b
            ld b,a                  ; a két botkormány
            ld a,(KB+2)             ; W
            and 04h
            jr nz,.u
            bit 1,b
            jr z,.nu
.u:         set 0,c
.nu:        ld a,(KB+4)             ; S
            and 04h
            jr nz,.d
            bit 2,b
            jr z,.nd
.d:         set 1,c
.nd:        ld a,(KB+4)             ; A
            and 40h
            jr nz,.l
            bit 6,b
            jr z,.nl
.l:         set 2,c
.nl:        ld a,(KB+4)             ; D
            and 02h
            jr nz,.r
            bit 5,b
            jr z,.nr
.r:         set 3,c
.nr:        ld a,c
            ret

; ismétlés: az új irány azonnal, tartva 12 kép után 3 képenként
dir_repeat: call read_dirs
            ld c,a
            ld a,(dir_last)
            cp c
            ld a,c
            ld (dir_last),a
            jr z,.same
            ld a,12
            ld (dir_cnt),a
            ld a,c
            ret
.same:      or a
            ret z
            ld a,(dir_cnt)
            dec a
            ld (dir_cnt),a
            jr nz,.none
            ld a,3
            ld (dir_cnt),a
            ld a,c
            ret
.none:      xor a
            ret

; ============================================================================
; véletlenszám (xorshift)
; ============================================================================
rnd:        ld hl,(seed)
            ld a,h
            rra
            ld a,l
            rra
            xor h
            ld h,a
            ld a,l
            rra
            ld a,h
            rra
            xor l
            ld l,a
            xor h
            ld h,a
            ld (seed),hl
            ret
; A = n: 0..n-1
rnd_n:      push bc
            push de
            ld c,a
            call rnd
            ld e,h
            ld d,0
            ld hl,0
            ld b,8
.m:         add hl,hl
            rl c
            jr nc,.n
            add hl,de
.n:         djnz .m
            ld a,h
            pop de
            pop bc
            ret
mix_seed:   ld hl,(seed)
            ld de,(frames)
            ld a,r
            xor l
            ld l,a
            ld a,h
            xor e
            xor d
            ld h,a
            or l
            jr nz,.ok
            inc l
.ok:        ld (seed),hl
            ret

; ============================================================================
; grafika (4 színű mód: 4 képpont/bájt, a képpont 0. bitje a felső, 1. bitje
; az alsó félbájtban)
; ============================================================================
COLTAB:     db 00h,0F0h,0Fh,0FFh

; A = szín (0..3) -> cpat
set_color:  push hl
            ld hl,COLTAB
            add a,l
            ld l,a
            jr nc,.n
            inc h
.n:         ld a,(hl)
            ld (cpat),a
            pop hl
            ret

; D = sor (0..239), E = x (0..255) -> HL = cím, C = maszk
pixaddr:    ld a,d
            and 3
            rrca
            rrca
            ld l,a
            ld a,e
            rrca
            rrca
            and 3Fh
            or l
            ld l,a
            ld a,d
            rrca
            rrca
            and 3Fh
            or 80h
            ld h,a
            ld a,e
            and 3
            ld c,88h
            ret z
.s:         rrc c
            dec a
            jr nz,.s
            ret

; képpont: D = sor, E = x, a szín a cpat-ban
plot:       ld a,d
            cp 240
            ret nc
            call pixaddr
putpix:     ld a,(xormode)
            or a
            jr nz,.x
            ld a,c
            cpl
            and (hl)
            ld b,a
            ld a,(cpat)
            and c
            or b
            ld (hl),a
            ret
.x:         ld a,(cpat)             ; XOR mód (BASIC MODE 3)
            and c
            xor (hl)
            ld (hl),a
            ret

; vízszintes szakasz: E = x, D = sor, B = hossz (1..), szín: cpat
hline:      ld a,b
            or a
            ret z
            call pixaddr
            ld a,(cpat)
            ld d,a
.lp:        ld a,c
            cp 88h
            jr nz,.px
            ld a,b
            cp 4
            jr c,.px
            ld (hl),d               ; egész bájt
            inc hl
            sub 4
            ld b,a
            ret z
            jr .lp
.px:        ld a,c
            cpl
            and (hl)
            ld e,a
            ld a,d
            and c
            or e
            ld (hl),a
            rrc c
            jr nc,.nx
            inc hl
.nx:        djnz .lp
            ret

; ugyanez XOR-ral (a szín helyett minden bit fordul: 0<->3, 1<->2)
hline_xor:  ld a,b
            or a
            ret z
            call pixaddr
.lp:        ld a,c
            cp 88h
            jr nz,.px
            ld a,b
            cp 4
            jr c,.px
            ld a,(hl)
            cpl
            ld (hl),a
            inc hl
            ld a,b
            sub 4
            ld b,a
            ret z
            jr .lp
.px:        ld a,(hl)
            xor c
            ld (hl),a
            rrc c
            jr nc,.nx
            inc hl
.nx:        djnz .lp
            ret

; téglalap: E = x, D = y, B = szélesség, C = magasság (cpat színnel)
fill_rect:  ld a,c
            or a
            ret z
.l:         push bc
            push de
            call hline
            pop de
            pop bc
            inc d
            dec c
            jr nz,.l
            ret
xor_rect:   ld a,c
            or a
            ret z
.l:         push bc
            push de
            call hline_xor
            pop de
            pop bc
            inc d
            dec c
            jr nz,.l
            ret

; függőleges szakasz: E = x, D = y1, B = y2 (D <= B), szín: cpat
vline:      ld a,b
            sub d
            ret c
            inc a
            ld b,a
            ld a,(xormode)
            or a
            jr nz,.slow
            call pixaddr            ; HL = cím, C = maszk
            ld d,c
            ld a,(cpat)
            and c
            ld e,a                  ; a képpont színe a maszkban
.l:         ld a,(hl)               ; (régi ^ szín) & maszk ^ régi
            xor e
            and d
            xor (hl)
            ld (hl),a
            ld a,l
            add a,64
            ld l,a
            jr nc,.n
            inc h
.n:         djnz .l
            ret
.slow:      push bc                 ; XOR módban képpontonként
            push de
            call plot
            pop de
            pop bc
            inc d
            djnz .slow
            ret

; egyenes (Bresenham): (lx0,ly0) -> (lx1,ly1), szín: cpat
line:       ld a,(lx1)
            ld hl,lx0
            sub (hl)
            ld b,1
            jr nc,.dxp
            neg
            ld b,-1
.dxp:       ld (ldx),a
            ld a,b
            ld (lsx),a
            ld a,(ly1)
            ld hl,ly0
            sub (hl)
            ld b,1
            jr nc,.dyp
            neg
            ld b,-1
.dyp:       ld (ldy),a
            ld a,b
            ld (lsy),a
            ; err = dx - dy
            ld a,(ldx)
            ld l,a
            ld h,0
            ld a,(ldy)
            ld e,a
            ld d,0
            or a
            sbc hl,de
            ld (lerr),hl
.lp:        ld a,(ly0)
            ld d,a
            ld a,(lx0)
            ld e,a
            call plot
            ld a,(lx0)
            ld hl,lx1
            cp (hl)
            jr nz,.go
            ld a,(ly0)
            ld hl,ly1
            cp (hl)
            ret z
.go:        ld hl,(lerr)
            add hl,hl               ; e2 = 2*err
            push hl
            ; if e2 > -dy : err -= dy, x += sx
            ld a,(ldy)
            ld e,a
            ld d,0
            add hl,de               ; e2 + dy > 0 ?
            bit 7,h
            jr nz,.nx
            ld a,h
            or l
            jr z,.nx
            ld hl,(lerr)
            or a
            sbc hl,de
            ld (lerr),hl
            ld a,(lsx)
            ld hl,lx0
            add a,(hl)
            ld (hl),a
.nx:        pop hl
            ; if e2 < dx : err += dx, y += sy
            ld a,(ldx)
            ld e,a
            ld d,0
            or a
            sbc hl,de               ; e2 - dx < 0 ?
            bit 7,h
            jr z,.lp
            ld hl,(lerr)
            add hl,de
            ld (lerr),hl
            ld a,(lsy)
            ld hl,ly0
            add a,(hl)
            ld (hl),a
            jr .lp

; a képernyő törlése A színnel
cls:        call set_color
            ld hl,VRAM
            ld de,VRAM+1
            ld bc,240*64-1
            ld a,(cpat)
            ld (hl),a
            ldir
            ret

; sorok törlése: D = első sor, C = sorok száma, A = szín
clear_rows: push bc
            push de
            call set_color
            pop de
            pop bc
.l:         call hline_full
            inc d
            dec c
            jr nz,.l
            ret

; paletta: HL = 4 bájt, utána a keret színe
set_palette:
            ld c,60h
            ld b,4
.l:         ld a,(hl)
            out (c),a
            inc hl
            inc c
            djnz .l
            ld a,(hl)
            out (0),a
            ret

; ============================================================================
; szöveg (6 x 10 képpontos betűk)
; ============================================================================
; A = karakter a (tx, ty) helyre; tfg = tinta, tbg = papír (0FFh: átlátszó)
; A = karakter a (tx, ty) helyre, 6x10 képpont; tinta: tfgp, papír: tbgp
; (tbg = 0FFh: átlátszó). Soronként a betű 6 bitjét eltolja (tx & 3) képponttal,
; a T11H / T11L táblából kapja a 2-3 érintett bájt maszkját, és bájtonként
; (régi ^ tinta) & maszk ^ régi írással rakja ki.
draw_char:  push hl
            push de
            push bc
            push iy
            sub 20h
            jr nc,.ok
            xor a
.ok:        cp 80h
            jr c,.ok2
            xor a
.ok2:       ld l,a
            ld h,0
            add hl,hl
            ld e,l
            ld d,h
            add hl,hl
            add hl,hl
            add hl,de               ; *10
            ld de,FONT
            add hl,de
            push hl
            pop iy                  ; IY = a betű képe
            ; a sorok száma: legfeljebb 10, a képernyő aljáig
            ld a,(ty)
            cp 240
            jp nc,.adv
            ld b,a
            ld a,240
            sub b
            cp 10
            jr c,.rc
            ld a,10
.rc:        ld (dc_rows),a
            ; eltolás a bájton belül (x & 3), hány bájtot érint (2 vagy 3)
            ld a,(tx)
            and 3
            ld (dc_s),a
            cp 3
            ld a,2
            jr c,.nb
            inc a
.nb:        ld (dc_n),a
            ld a,(ty)
            ld d,a
            ld a,(tx)
            ld e,a
            call pixaddr
            ex de,hl                ; DE = az első bájt
            ld a,(tbg)
            cp 0FFh
            call nz,dc_paper        ; nem átlátszó: előbb a papír
.row:       ld a,(iy+0)
            inc iy
            ld b,a
            ld c,0
            ld a,(dc_s)
            or a
            jr z,.ns
.sh:        srl b
            rr c
            dec a
            jr nz,.sh
.ns:        ld l,b
            ld h,high T11H
            ld b,(hl)               ; 1. bájt maszkja
            inc h                   ; T11L
            ld a,(hl)               ; 2. bájt
            ld l,c
            dec h
            ld c,(hl)               ; 3. bájt
            ld h,a
            ld a,(tfgp)
            ld l,a
            ex de,hl                ; HL = képernyő, D = 2. maszk, E = tinta
            push hl
            ld a,(hl)
            xor e
            and b
            xor (hl)
            ld (hl),a
            inc hl
            ld a,(hl)
            xor e
            and d
            xor (hl)
            ld (hl),a
            ld a,(dc_n)
            cp 3
            jr c,.two
            inc hl
            ld a,(hl)
            xor e
            and c
            xor (hl)
            ld (hl),a
.two:       pop hl
            ld bc,64
            add hl,bc
            ex de,hl                ; DE = a következő sor
            ld hl,dc_rows
            dec (hl)
            jr nz,.row
.adv:       ld a,(tx)
            add a,6
            ld (tx),a
            pop iy
            pop bc
            pop de
            pop hl
            ret

; a betűhely kitöltése papírral: DE = az első bájt, dc_rows sor, dc_s, dc_n
dc_paper:   push de
            ld a,(dc_s)
            ld b,0FCh
            ld c,0
            or a
            jr z,.ns
.sh:        srl b
            rr c
            dec a
            jr nz,.sh
.ns:        ld l,b
            ld h,high T11H
            ld b,(hl)
            inc h
            ld a,(hl)
            ld l,c
            dec h
            ld c,(hl)
            ld h,a
            ld a,(tbgp)
            ld l,a
            ex de,hl                ; HL = képernyő, B/D/C = maszkok, E = papír
            ld a,(dc_rows)
.r:         push af
            push hl
            ld a,(hl)
            xor e
            and b
            xor (hl)
            ld (hl),a
            inc hl
            ld a,(hl)
            xor e
            and d
            xor (hl)
            ld (hl),a
            ld a,(dc_n)
            cp 3
            jr c,.two
            inc hl
            ld a,(hl)
            xor e
            and c
            xor (hl)
            ld (hl),a
.two:       pop hl
            push bc
            ld bc,64
            add hl,bc
            pop bc
            pop af
            dec a
            jr nz,.r
            pop de
            ret

; a T11H / T11L táblák: [i] = (i >> 4) * 11h, ill. (i & 0Fh) * 11h
; (egy 4 képpontos félbájt -> a két színbitre kiterjesztett bájtmaszk)
make_t11:   ld hl,T11H
            ld b,0
.l:         ld a,b
            rrca
            rrca
            rrca
            rrca
            and 0Fh
            ld c,a
            rlca
            rlca
            rlca
            rlca
            or c
            ld (hl),a
            inc h
            ld a,b
            and 0Fh
            ld c,a
            rlca
            rlca
            rlca
            rlca
            or c
            ld (hl),a
            dec h
            inc l
            inc b
            jr nz,.l
            ret

; tinta és papír: A = tinta, C = papír (0FFh: átlátszó)
set_text_col:
            ld (tfg),a
            push hl
            ld hl,COLTAB
            add a,l
            ld l,a
            jr nc,.n
            inc h
.n:         ld a,(hl)
            ld (tfgp),a
            ld a,c
            ld (tbg),a
            cp 0FFh
            jr z,.t
            ld hl,COLTAB
            add a,l
            ld l,a
            jr nc,.n2
            inc h
.n2:        ld a,(hl)
            ld (tbgp),a
.t:         pop hl
            ret

; HL = 0-végű szöveg a (tx, ty) helyre
draw_str:   ld a,(hl)
            or a
            ret z
            inc hl
            call draw_char
            jr draw_str

; szöveg hossza képpontban: HL -> A
str_width:  push hl
            ld b,0
.l:         ld a,(hl)
            or a
            jr z,.e
            inc hl
            ld a,b
            add a,6
            ld b,a
            jr .l
.e:         ld a,b
            pop hl
            ret

; HL = szöveg középre, D = sor
draw_center:
            ld a,d
            ld (ty),a
            call str_width
            ld b,a
            ld a,0
            sub b
            srl a
            ld (tx),a
            jp draw_str

; árnyékos szöveg (menü): HL = szöveg, E = x, D = y; árnyék 3, betű tfg
draw_shadow:
            push hl
            push de
            ld a,(tfg)
            push af
            ld a,e
            inc a
            ld (tx),a
            ld a,d
            inc a
            ld (ty),a
            ld a,3
            ld c,0FFh
            call set_text_col
            call draw_str
            pop af
            ld c,0FFh
            call set_text_col
            pop de
            pop hl
            ld a,e
            ld (tx),a
            ld a,d
            ld (ty),a
            jp draw_str

; HL = szám -> decimális szöveg a NUMBUF-ba (0-végű), HL = NUMBUF
num_str:    ld de,NUMBUF
            push de
            ld b,0                  ; volt már nem 0 számjegy?
            ld ix,DEC_TAB
.dig:       ld c,(ix+0)
            ld a,(ix+1)
            ld (dtmp),a
            ld a,c
            or a
            jr nz,.go
            ld a,(dtmp)
            or a
            jr z,.last
.go:        push de
            ld e,c
            ld a,(dtmp)
            ld d,a
            ld a,'0'-1
.sub:       inc a
            or a
            sbc hl,de
            jr nc,.sub
            add hl,de
            pop de
            cp '0'
            jr nz,.put
            inc b
            dec b
            jr z,.skip
.put:       ld (de),a
            inc de
            ld b,1
.skip:      inc ix
            inc ix
            jr .dig
.last:      ld a,l
            add a,'0'
            ld (de),a
            inc de
            xor a
            ld (de),a
            pop hl
            ret
DEC_TAB:    dw 10000,1000,100,10,0

; két jegyű szám nullával: A (0..99) -> (DE)
two_dig:    ld b,'0'-1
.l:         inc b
            sub 10
            jr nc,.l
            add a,10+'0'
            ld c,a
            ld a,b
            ld (de),a
            inc de
            ld a,c
            ld (de),a
            inc de
            ret

; HL = 0-végű szöveg másolása (DE)-be, DE a végére (a 0-ra) mutat
str_cat:    ld a,(hl)
            ld (de),a
            or a
            ret z
            inc hl
            inc de
            jr str_cat

; ============================================================================
; bevezető (mint a BASIC 4-13. sora)
; ============================================================================
PAL_INTRO:  db 01h,54h,14h,01h, 02h
intro:      ld a,104                ; a csillag (80..100. sor) alá
            call set_irq
            ld hl,PAL_INTRO
            call set_palette
            xor a
            call cls
            call intro_text
            ; fénysugár (BASIC 6. sor): XOR-ral rajzolt legyező a (128,65)
            ; csúcsból; a vezető vonal után 20 képponttal a záró vonal ugyanazt
            ; újra XOR-olja, így csak egy keskeny fénysáv fut át a szövegen.
            ; A 3. szín a háttéren láthatatlan (= 0. szín), a szövegen a 2.
            ; színt az 1. (világos) színre váltja.
            ld a,1
            ld (xormode),a
            ld a,3
            call set_color
            ld b,0                  ; vezető vonal: x = 0,2,..,254
.fan:       push bc
            ld a,b
            call beam
            pop bc
            push bc
            ld a,b
            sub 20                  ; záró vonal: x-20 (ha >= 0)
            call nc,beam
            halt
            pop bc
            inc b
            inc b
            jr nz,.fan              ; 254+2 = 0: vége
            ld b,236                ; a maradék záró vonalak
.f4:        push bc
            ld a,b
            call beam
            halt
            halt
            pop bc
            inc b
            inc b
            jr nz,.f4
            ; csillanás (BASIC 9-10. sor): XOR-ral nő, majd ugyanígy eltűnik,
            ; közben egy rövid, magas csippanás
            ld hl,SEQ_PING
            call play_seq
            ld a,1
            call set_color
            ; a csillag kirajzolva, egy kép, majd ugyanazzal az XOR-ral törölve
            ld c,0
.st:        call star_flash         ; nő: 0..10
            inc c
            ld a,c
            cp 11
            jr c,.st
            ld b,4                  ; teljes méretben kitart
.hold:      push bc
            ld c,10
            call star_flash
            pop bc
            djnz .hold
            ld c,10
.st2:       call star_flash         ; visszahúzódik: 10..0
            dec c
            jp p,.st2
            xor a
            ld (xormode),a
            call snd_stop
            ld b,25
.w:         halt
            djnz .w
            ret

STARX       equ 191             ; a „COMPUTER” szó vége
STARY       equ 90
; a fénysugár egy vonala: (128,65) -> (A,110)
beam:       ld (lx1),a
            ld a,128
            ld (lx0),a
            ld a,65
            ld (ly0),a
            ld a,110
            ld (ly1),a
            jp line

; a csillag: C = méret (képpont)
; C = méret: a csillag kirajzolása, 1 kép várás, törlés (C megmarad)
star_flash: push bc
            call star
            halt
            pop bc
            push bc
            call star
            pop bc
            ret

; a csillag XOR-ral: vízszintes és függőleges vonal (±C), átlósan
; egy rövidebb X (±C/2), és a középpont (4 vonal XOR-ja kioltaná).
; Közvetlen képpontírással, hogy a törlés + rajzolás bőven beférjen egy képbe.
star:       ld a,c
            ld (star_c),a
            srl a
            ld (star_d),a
            ; vízszintes: (X-c, Y), 2c+1 képpont
            ld a,STARX
            sub c
            ld e,a
            ld d,STARY
            call pixaddr
            ld a,(star_c)
            add a,a
            inc a
            ld b,a
.h:         ld a,(cpat)
            and c
            xor (hl)
            ld (hl),a
            rrc c
            jr nc,.h1
            inc hl
.h1:        djnz .h
            ; függőleges: (X, Y-c), 2c+1 képpont
            ld a,(star_c)
            ld b,a
            ld a,STARY
            sub b
            ld d,a
            ld e,STARX
            call pixaddr
            ld a,(star_c)
            add a,a
            inc a
            ld b,a
            ld de,64
.v:         ld a,(cpat)
            and c
            xor (hl)
            ld (hl),a
            add hl,de
            djnz .v
            ; átló: (X-d, Y-d) -> (X+d, Y+d)
            ld a,(star_d)
            ld h,a
            ld a,STARX
            sub h
            ld e,a
            ld a,STARY
            sub h
            ld d,a
            ld a,h
            add a,a
            inc a
            ld b,a
.d1:        push bc
            push de
            call plot
            pop de
            pop bc
            inc e
            inc d
            djnz .d1
            ; átló: (X-d, Y+d) -> (X+d, Y-d)
            ld a,(star_d)
            ld h,a
            ld a,STARX
            sub h
            ld e,a
            ld a,STARY
            add a,h
            ld d,a
            ld a,h
            add a,a
            inc a
            ld b,a
.d2:        push bc
            push de
            call plot
            pop de
            pop bc
            inc e
            dec d
            djnz .d2
            ; a középpont
            ld d,STARY
            ld e,STARX
            call plot
            ld a,(star_c)
            ld c,a
            ret

intro_text: ld a,2
            ld c,0FFh
            call set_text_col
            ld hl,T_KKS
            ld d,80
            call draw_center
            ld hl,T_VTV
            ld d,90
            call draw_center
            ld hl,T_ASM
            ld d,100
            jp draw_center
T_KKS:      db "KKS2003",0
T_VTV:      db "VIDEOTON TV COMPUTER",0
T_ASM:      db "ASSEMBLY",0

; ============================================================================
; menü
; ============================================================================
PAL_MENU:   db 01h,44h,54h,00h, 02h
SCROLL_Y    equ 29
MUSIC_GAP   equ 2               ; a menüzene: 9+2 kép hangonként (a BASIC-ben a
                                ; futószöveg kiírása adta ezt a szünetet)

menu:       ld a,40
            call set_irq
            call snd_stop
            xor a
            ld (timer_on),a
            ld hl,PAL_MENU
            call set_palette
            xor a
            call cls
            call draw_logo
            ld a,1
            call set_color
            ld e,0                  ; a vonalak a logó alatt (BASIC 7609)
            ld d,27
            ld b,0
            call hline_full
            ld d,41
            call hline_full
            ld d,199
            call hline_full
            call menu_items
            ld a,1
            ld c,0FFh
            call set_text_col
            ld hl,T_COPY
            ld d,229
            call draw_center
            ld hl,SCROLL_TXT
            ld (scr_ptr),hl
            xor a
            ld (scr_col),a
            ld hl,SCRBUF
            ld de,SCRBUF+1
            ld bc,10*30-1
            ld (hl),a
            ldir
            ld hl,MUSIC
            ld a,MUSIC_GAP
            call play_seq_g
            call wait_release
.loop:      halt
            call scroll_step
            call poll_keys
            KEYTEST 0,40h           ; 1
            jp nz,menu_1
            KEYTEST 0,04h           ; 2
            jp nz,menu_2
            KEYTEST 0,02h           ; 3
            jp nz,menu_3
            KEYTEST 0,80h           ; 4
            jp nz,menu_4
            KEYTEST 0,01h           ; 5
            jp nz,menu_5
            KEYTEST 0,10h           ; 6
            jp nz,menu_6
            jr .loop

; teljes szélességű vonal: D = sor
hline_full: push de
            push bc
            ld e,0
            call pixaddr
            ld a,(cpat)
            ld b,64
.l:         ld (hl),a
            inc hl
            djnz .l
            pop bc
            pop de
            ret

menu_items: ld a,2
            ld (tfg),a
            ld hl,MENU_TXT
            ld d,65
.l:         ld a,(hl)
            or a
            ret z
            push de
            ld e,25
            call draw_shadow
            inc hl                  ; a 0 után
            pop de
            ld a,d
            add a,20
            ld d,a
            cp 185
            jr c,.l
            ld e,100
            call draw_shadow
            ret

; a kiválasztott menüpont kiemelése: A = sorszám (0..5)
menu_mark:  push af
            ld b,a
            ld hl,MENU_TXT
            inc b
.f:         dec b
            jr z,.got
.s:         ld a,(hl)
            inc hl
            or a
            jr nz,.s
            jr .f
.got:       pop af
            ld c,a
            add a,a
            add a,a
            ld b,a
            add a,a
            add a,a
            add a,b                 ; *20
            add a,65
            ld d,a
            ld e,25
            ld a,1
            ld (tfg),a
            jp draw_shadow

MENU_TXT:   db "1. Könnyű játék (5x5)",0
            db "2. Normál játék (10x10)",0
            db "3. Nehéz játék (15x15)",0
            db "4. Szint kiválasztása",0
            db "5. Véletlengenerált játék",0
            db "6. Játékleírás",0
            db "Válassz 1-6-ig!",0
            db 0
T_COPY:     db "(C) 2022 KKS2003 - gépi kód: 2026",0

draw_logo:  ld hl,LOGO
            ld b,LOGO_N
.l:         push bc
            ld c,1
.c:         push bc
            push hl
            ld a,c
            call set_color
            pop hl
            push hl
            ld a,c
            dec a
            add a,(hl)
            ld e,a
            inc hl
            ld d,(hl)
            inc hl
            ld b,(hl)
            call vline
            pop hl
            pop bc
            inc c
            ld a,c
            cp 4
            jr c,.c
            inc hl
            inc hl
            inc hl
            pop bc
            djnz .l
            ret

; görgetett felirat: 1 képpont / kép, a 29..38. sorban, x = 8..247.
; A szöveg egy 1 bit/képpontos pufferben (SCRBUF, soronként 30 bájt) gördül;
; képenként előbb a puffer kerül a képernyőre (a 2. szín az alsó félbájt:
; a bal 4 képpont = a felső 4 bit, a jobb 4 = az alsó 4 bit), utána a puffer
; tolódik egy képponttal balra, jobbról a következő betűoszloppal.
scroll_step:
            ld de,SCRBUF
            ld hl,8000h+SCROLL_Y*64+2
            ld c,10
.wr:        push hl
            rept 30
            ld a,(de)
            ld b,a
            rrca
            rrca
            rrca
            rrca
            and 0Fh
            ld (hl),a
            inc l
            ld a,b
            and 0Fh
            ld (hl),a
            inc l
            inc de
            endr
            pop hl
            ld a,l
            add a,64
            ld l,a
            jr nc,.wn
            inc h
.wn:        dec c
            jp nz,.wr
            ; a betű glifje: HL = FONT + (kód-20h)*10
            ld hl,(scr_ptr)
            ld a,(hl)
            sub 20h
            ld l,a
            ld h,0
            add hl,hl
            ld e,l
            ld d,h
            add hl,hl
            add hl,hl
            add hl,de
            ld de,FONT
            add hl,de
            ex de,hl                ; DE = a glif
            ld hl,SCRBUF+29         ; az 1. sor utolsó bájtja
            ld c,10
.sr:        ld a,(scr_col)
            ld b,a
            ld a,(de)
            inc de
            inc b
.sh:        dec b
            jr z,.got
            add a,a
            jr .sh
.got:       add a,a                 ; a képpont a C-be
            rept 30
            rl (hl)
            dec hl
            endr
            push de
            ld de,60
            add hl,de
            pop de
            dec c
            jp nz,.sr
            ; a következő oszlop
            ld a,(scr_col)
            inc a
            cp 6
            jr c,.s
            ld hl,(scr_ptr)
            inc hl
            ld a,(hl)
            or a
            jr nz,.s2
            ld hl,SCROLL_TXT
.s2:        ld (scr_ptr),hl
            xor a
.s:         ld (scr_col),a
            ret

SCROLL_TXT: db "Nonogram ... (C) 2022 by KKS2003 / Zene: Cyberrun (ZX Spectrum) / "
            db "Irányítás: Mozgatás: botkormány vagy W, A, S, D; Mező váltása: tűz vagy szóköz; "
            db "X lerakása: x; Mező törlése: c; Visszalépés: u; Segítség: h, j, ő; "
            db "Kilépés a menübe: ESC; Kurzor alakja: 0-5 / Üdv a TVC csoport tagjainak!!!"
            db "                                        ",0

menu_1:     ld a,0
            call menu_mark
            call mix_seed
            ld a,PZ_COUNT_1
            call rnd_n
            ld c,1
            jr start_level
menu_2:     ld a,1
            call menu_mark
            call mix_seed
            ld a,PZ_COUNT_2
            call rnd_n
            ld c,2
            jr start_level
menu_3:     ld a,2
            call menu_mark
            call mix_seed
            ld a,PZ_COUNT_3
            call rnd_n
            ld c,3
            ; A = szint - 1, C = nehézség
start_level:
            ld (level),a
            ld a,c
            ld (difficulty),a
            ld hl,PZ_TAB_1
            dec c
            jr z,.t
            ld hl,PZ_TAB_2
            dec c
            jr z,.t
            ld hl,PZ_TAB_3
.t:         ld a,(level)
            add a,a
            ld e,a
            ld d,0
            add hl,de
            ld e,(hl)
            inc hl
            ld d,(hl)
            ex de,hl
            call load_puzzle
            ld hl,level
            inc (hl)                ; 1-től számozva
            jp game

menu_5:     ld a,4
            call menu_mark
            call mix_seed
            call random_puzzle
            xor a
            ld (level),a
            jp game

menu_6:     ld a,5
            call menu_mark
            call menu_wipe
            call snd_stop
            jp help_screen

; a menü letörlése „redőnnyel”: 16 képpontos sávokban, képenként egy
; újabb sorral, 16 kép alatt (a zene közben szól)
menu_wipe:  xor a
            call set_color
            ld c,0
.s:         halt
            ld d,c
.l:         ld e,0
            ld b,0
            call hline_full
            ld a,d
            add a,16
            ld d,a
            cp 240
            jr c,.l
            inc c
            ld a,c
            cp 16
            jr c,.s
            ret

; ---- 4. szint kiválasztása ----------------------------------------------------
menu_4:     ld a,3
            call menu_mark
            ld d,202
            ld c,23
            xor a
            call clear_rows
            ld a,2
            ld (tfg),a
            ld hl,T_DIFF
            ld e,25
            ld d,202
            call draw_shadow
.k:         halt
            call scroll_step
            call poll_keys
            KEYTEST 7,08h           ; ESC
            jp nz,menu
            ld c,1
            KEYTEST 0,40h
            jr nz,.d
            inc c
            KEYTEST 0,04h
            jr nz,.d
            inc c
            KEYTEST 0,02h
            jr z,.k
.d:         ld a,c
            ld (difficulty),a
            add a,'0'
            ld (STRBUF),a
            xor a
            ld (STRBUF+1),a
            ld hl,STRBUF
            ld e,25+16*6
            ld d,202
            call draw_shadow
            ld a,(difficulty)
            ld b,PZ_COUNT_1
            dec a
            jr z,.m
            ld b,PZ_COUNT_2
            dec a
            jr z,.m
            ld b,PZ_COUNT_3
.m:         ld a,b
            ld (maxlevel),a
            ; "Szint (1-NN):"
            ld de,STRBUF
            ld hl,T_LEV1
            call str_cat
            ld a,(maxlevel)
            call two_dig
            ld hl,T_LEV2
            call str_cat
            ld hl,STRBUF
            ld e,25
            ld d,214
            call draw_shadow
            ; szám beírása
.in0:       xor a
            ld (innum),a
            ld (indig),a
.in:        call show_input
.k2:        halt
            call scroll_step
            call poll_keys
            KEYTEST 7,08h
            jp nz,menu
            KEYTEST 5,10h           ; RETURN
            jr nz,.ent
            KEYTEST 5,01h           ; DEL
            jr nz,.del
            call digit_key
            jr c,.k2
            ld c,a
            ld a,(indig)
            cp 2
            jr nc,.k2
            inc a
            ld (indig),a
            ld a,(innum)
            ld b,a
            add a,a
            add a,a
            add a,b
            add a,a
            add a,c
            ld (innum),a
            jr .in
.del:       xor a
            ld (innum),a
            ld (indig),a
            jr .in
.ent:       ld a,(innum)
            or a
            jr z,.in0
            ld b,a
            ld a,(maxlevel)
            cp b
            jr c,.in0
            ld a,b
            dec a
            ld c,a
            ld a,(difficulty)
            ld b,a
            ld a,c
            ld c,b
            jp start_level

show_input: ld a,0
            call set_color
            ld e,25+15*6
            ld d,214
            ld b,30
            ld c,11
            call fill_rect
            ld de,STRBUF+16
            ld a,(indig)
            or a
            jr z,.e
            push de
            ld a,(innum)
            ld l,a
            ld h,0
            call num_str
            pop de
            call str_cat
.e:         ld a,'_'
            ld (de),a
            inc de
            xor a
            ld (de),a
            ld hl,STRBUF+16
            ld e,25+15*6
            ld d,214
            ld a,2
            ld (tfg),a
            jp draw_shadow

; a lenyomott számjegy: A = 0..9, NC; ha nincs: C
digit_key:  ld hl,DIGIT_KEYS
            ld c,0
.l:         ld e,(hl)               ; sor
            inc hl
            ld d,(hl)               ; maszk
            inc hl
            push hl
            ld a,e
            add a,KNEW & 255
            ld l,a
            ld a,KNEW / 256
            adc a,0
            ld h,a
            ld a,(hl)
            pop hl
            and d
            jr nz,.f
            inc c
            ld a,c
            cp 10
            jr c,.l
            scf
            ret
.f:         ld a,c
            or a
            ret
DIGIT_KEYS: db 0,08h, 0,40h, 0,04h, 0,02h, 0,80h, 0,01h, 0,10h, 1,80h, 1,02h, 1,04h

T_DIFF:     db "Nehézség (1-3):",0
T_LEV1:     db "Szint (1-",0
T_LEV2:     db "):",0

; ============================================================================
; játékleírás
; ============================================================================
PAL_HELP:   db 01h,44h,54h,55h, 02h
help_screen:
            ld hl,PAL_HELP
            call set_palette
            xor a
            call cls
            ld a,3
            ld c,0FFh
            call set_text_col
            ld hl,HELP_TXT
            ld d,4
.l:         ld a,(hl)
            cp 0FFh
            jr z,.end
            or a
            jr nz,.t
            inc hl                  ; üres sor: fél sor köz
            ld a,d
            add a,5
            ld d,a
            jr .l
.t:         cp 1
            jr nz,.n
            inc hl                  ; 1: sárga sor
            ld a,2
            ld c,0FFh
            call set_text_col
            jr .t2
.n:         ld a,3
            ld c,0FFh
            call set_text_col
.t2:        ld a,6
            ld (tx),a
            ld a,d
            ld (ty),a
            call draw_str
            inc hl
            ld a,d
            add a,10
            ld d,a
            jr .l
.end:       ld a,2
            ld c,0FFh
            call set_text_col
            ld hl,T_CONT
            ld d,227
            call draw_center
            call wait_release
.k:         halt
            call poll_keys
            KEYTEST 7,20h           ; SPACE
            jr nz,.x
            KEYTEST 7,08h           ; ESC
            jr z,.k
.x:         call menu_wipe          ; a leírás letörlése redőnnyel
            jp menu
T_CONT:     db "FOLYTATÁS: SZÓKÖZ",0

HELP_TXT:   db 1,"A JÁTÉK",0
            db "A rejtvény egy téglalap alakú, négyzet-",0
            db "rácsos hálóból áll, amelynek az egyik",0
            db "vízszintes és az egyik függőleges oldala",0
            db "mellett számok állnak. Ezek azt jelzik,",0
            db "hogy az adott sorban vagy oszlopban",0
            db "mekkora méretű sötét blokkok követik",0
            db "egymást. Minden beszínezett blokkot",0
            db "tetszőleges számú (legalább egy) üres",0
            db "hely választ el egymástól. A játék célja,",0
            db "hogy minden négyzetről eldöntsük, be",0
            db "van-e színezve vagy nem.",0
            db 0
            db 1,"IRÁNYÍTÁS",0
            db "Mozgatás:      botkormány vagy W,A,S,D",0
            db "Mező váltása:  tűz vagy szóköz",0
            db "X lerakása:    x (vagy ACC)",0
            db "Mező törlése:  c     Visszalépés: u",0
            db "Segítség:      h oszlop, j sor,",0
            db "               ő a megoldás a kis képen",0
            db "Kurzor alakja: 0-5   Menü: ESC",0
            db 0FFh

; ============================================================================
; feladvány betöltése, véletlen feladvány, segítő számok
; ============================================================================
; HL = feladvány: szélesség, magasság, soronként 2 bájt (b15 = 0. oszlop), név
load_puzzle:
            ld a,(hl)
            ld (pw),a
            inc hl
            ld a,(hl)
            ld (ph),a
            inc hl
            call clear_boards
            ld de,SOL
            ld a,(ph)
            ld c,a
.row:       ld a,(hl)
            inc hl
            push hl
            ld l,(hl)
            ld h,a
            push de
            ld b,16
.b:         xor a
            add hl,hl
            rla
            ld (de),a
            inc de
            djnz .b
            pop de
            ld a,e
            add a,16
            ld e,a
            pop hl
            inc hl
            dec c
            jr nz,.row
            ld (name_ptr),hl
            ret

clear_boards:
            push hl
            ld hl,SOL
            ld de,SOL+1
            ld bc,512-1
            ld (hl),0
            ldir
            pop hl
            ret

random_puzzle:
            ld a,11
            call rnd_n
            add a,5
            ld (pw),a
            ld a,11
            call rnd_n
            add a,5
            ld (ph),a
            call clear_boards
            ld a,(ph)
            ld c,a
            ld hl,SOL
.r:         push hl
            ld a,(pw)
            ld b,a
.c:         push hl
            call rnd
            ld a,h
            pop hl
            and 1
            ld (hl),a
            inc hl
            djnz .c
            pop hl
            ld de,16
            add hl,de
            dec c
            jr nz,.r
            ld hl,T_RANDOM
            ld (name_ptr),hl
            ret
T_RANDOM:   db "Véletlen",0

; futamok: HL = első cella, DE = lépés, B = hossz, a 1 értékű cellák
; -> RUNBUF, A = darabszám
calc_runs:  ld ix,RUNBUF
            ld c,0
.l:         ld a,(hl)
            cp 1
            jr nz,.e
            inc c
            jr .n
.e:         ld a,c
            or a
            jr z,.n
            ld (ix+0),c
            inc ix
            ld c,0
.n:         add hl,de
            djnz .l
            ld a,c
            or a
            jr z,.d
            ld (ix+0),c
            inc ix
.d:         push ix
            pop hl
            ld a,l
            sub RUNBUF & 255
            ret

; a segítő számok kiszámítása (a megoldásból)
calc_clues: ld hl,RCLUE
            ld de,RCLUE+1
            ld bc,256-1
            ld (hl),0
            ldir
            xor a
            ld (rmax),a
            ld (cmax),a
            ld c,0                  ; sor
.r:         push bc
            ld a,c
            add a,a
            add a,a
            add a,a
            add a,a
            ld l,a
            ld h,SOL/256
            ld de,1
            ld a,(pw)
            ld b,a
            call calc_runs
            pop bc
            call store_row
            inc c
            ld a,(ph)
            cp c
            jr nz,.r
            ld c,0
.c:         push bc
            ld l,c
            ld h,SOL/256
            ld de,16
            ld a,(ph)
            ld b,a
            call calc_runs
            pop bc
            call store_col
            inc c
            ld a,(pw)
            cp c
            jr nz,.c
            ret
; A = darab, C = sor
store_row:  or a
            jr nz,.n
            ld (RUNBUF),a           ; üres sor: egy 0
            inc a
.n:         ld b,0
            ld hl,RCNT
            add hl,bc
            ld (hl),a
            ld hl,rmax
            cp (hl)
            jr c,.m
            ld (hl),a
.m:         ld b,a
            ld a,c
            add a,a
            add a,a
            add a,a
            ld e,a
            ld d,RCLUE/256
            ld a,RCLUE & 255
            add a,e
            ld e,a
            ld hl,RUNBUF
.cp:        ld a,(hl)
            ld (de),a
            inc hl
            inc de
            djnz .cp
            ret
store_col:  or a
            jr nz,.n
            xor a
            ld (RUNBUF),a
            ld a,1
.n:         ld b,0
            ld hl,CCNT
            add hl,bc
            ld (hl),a
            ld hl,cmax
            cp (hl)
            jr c,.m
            ld (hl),a
.m:         ld b,a
            ld a,c
            add a,a
            add a,a
            add a,a
            ld e,a
            ld d,CCLUE/256
            ld a,CCLUE & 255
            add a,e
            ld e,a
            ld hl,RUNBUF
.cp:        ld a,(hl)
            ld (de),a
            inc hl
            inc de
            djnz .cp
            ret

; ============================================================================
; a játéktér elrendezése
; ============================================================================
AREA_Y      equ 13
AREA_H      equ 214
; cellaméretek (sor-, oszloptávolság), a nagyobbtól
PITCHES:    db 30,26, 26,22, 24,20, 22,19, 20,17, 18,16, 16,14, 14,12, 13,11, 12,10, 11,10, 10,9, 9,8, 0

layout:     ; a sorok segítő számainak szélessége: rmax*9+1
            ld a,(rmax)
            ld b,a
            add a,a
            add a,a
            add a,a
            add a,b
            inc a
            ld (rcw),a
            ld a,(cmax)
            add a,a
            add a,a
            add a,a
            inc a
            ld (cch),a
            ld hl,PITCHES
.try:       ld a,(hl)
            or a
            jr z,.last
            ld (py_),a
            inc hl
            ld a,(hl)
            ld (px_),a
            inc hl
            ; szélesség: rcw + pw*px + 1 <= 252
            ld a,(pw)
            ld b,a
            ld a,(px_)
            call mul8               ; HL? -> A*B a DE-ben
            ld a,(rcw)
            add a,e
            ld e,a
            jr nc,.w1
            inc d
.w1:        inc de
            push hl
            ld hl,252
            or a
            sbc hl,de
            pop hl
            jr c,.try
            ld a,e
            ld (totw),a
            ; magasság: cch + ph*py + 1 <= AREA_H
            ld a,(ph)
            ld b,a
            ld a,(py_)
            call mul8
            ld a,(cch)
            add a,e
            ld e,a
            jr nc,.h1
            inc d
.h1:        inc de
            push hl
            ld hl,AREA_H
            or a
            sbc hl,de
            pop hl
            jr c,.try
            ld a,e
            ld (toth),a
            jr .ok
.last:      ld a,9
            ld (py_),a
            ld a,8
            ld (px_),a
.ok:        ; gx = (256 - totw)/2 + rcw ; gy = AREA_Y + (AREA_H - toth)/2 + cch
            ld a,(totw)
            ld b,a
            xor a
            sub b
            srl a
            ld b,a
            ld a,(rcw)
            add a,b
            ld (gx),a
            ld a,(toth)
            ld b,a
            ld a,AREA_H
            sub b
            srl a
            add a,AREA_Y
            ld b,a
            ld a,(cch)
            add a,b
            ld (gy),a
            ; a cellák helye
            ld hl,COLX
            ld a,(gx)
            inc a
            ld b,16
            ld c,a
.cx:        ld (hl),c
            inc hl
            ld a,(px_)
            add a,c
            ld c,a
            djnz .cx
            ld hl,ROWY
            ld a,(gy)
            inc a
            ld b,16
            ld c,a
.cy:        ld (hl),c
            inc hl
            ld a,(py_)
            add a,c
            ld c,a
            djnz .cy
            ; a kis kép: a bal felső sarokban vagy a rácstól jobbra, ahol
            ; nagyobb méretben elfér (3, 2, 1 képpont / cella)
            ld a,(gx)
            ld hl,rcw
            sub (hl)
            ld (cornx),a
            ld a,(gy)
            ld hl,cch
            sub (hl)
            ld (corny),a
            ld a,(totw)             ; a jobb oldali hely: (256-totw)/2 - 6
            ld b,a
            xor a
            sub b
            srl a
            sub 6
            jr nc,.rs
            xor a
.rs:        ld (rspace),a
            ld a,(ph)
            ld b,a
            ld a,(py_)
            call mul8
            ld a,e
            ld (gridh),a
            ld c,3
.ts:        ld a,(pw)               ; DE = pw*s+2, HL: ph*s+2
            ld b,a
            ld a,c
            call mul8
            ld a,e
            add a,2
            ld (tw_),a
            ld a,(ph)
            ld b,a
            ld a,c
            call mul8
            ld a,e
            add a,2
            ld (th_),a
            ; a sarok?
            ld a,(rcw)
            dec a
            ld hl,tw_
            cp (hl)
            jr c,.tr
            ld a,(cch)
            dec a
            ld hl,th_
            cp (hl)
            jr c,.tr
            ; a sarokban, középre
            ld a,c
            ld (ths),a
            ld a,(rcw)
            dec a
            ld hl,tw_
            sub (hl)
            srl a
            ld hl,cornx
            add a,(hl)
            inc a
            ld (thx),a
            ld a,(cch)
            dec a
            ld hl,th_
            sub (hl)
            srl a
            ld hl,corny
            add a,(hl)
            inc a
            ld (thy),a
            ret
.tr:        ; jobbra?
            ld a,(rspace)
            ld hl,tw_
            cp (hl)
            jr c,.tn
            ld a,(gridh)
            ld hl,th_
            cp (hl)
            jr c,.tn
            ld a,c
            ld (ths),a
            ld a,(gx)
            ld hl,totw
            add a,(hl)
            ld hl,rcw
            sub (hl)
            add a,6+1
            ld (thx),a
            ld a,(gy)
            inc a
            ld (thy),a
            ret
.tn:        dec c
            jp nz,.ts
            xor a
            ld (ths),a
            ret

; DE = A * B (8 bites)
mul8:       push hl
            push bc
            ld e,a
            ld d,0
            ld hl,0
            inc b
.l:         dec b
            jr z,.e
            add hl,de
            jr .l
.e:         ex de,hl
            pop bc
            pop hl
            ret

; ============================================================================
; a játéktér rajzolása
; ============================================================================
PAL_GAME:   db 00h,41h,54h,55h, 00h

draw_board: ld hl,PAL_GAME
            call set_palette
            xor a
            call cls
            ; felső és alsó sáv
            ld d,0
            ld c,11
            ld a,C_BLUE
            call clear_rows
            ld d,229
            ld c,11
            ld a,C_BLUE
            call clear_rows
            call draw_top
            ; a rács vonalai: 5-ösével és a szélén fehér
            ld a,C_WHITE
            call set_color
            ld c,0                  ; függőleges vonalak
.vl:        ld a,c
            or a
            jr z,.v
            ld a,(pw)
            cp c
            jr z,.v
            ld a,c
.m5:        sub 5
            jr z,.v
            jr nc,.m5
            jr .vn
.v:         push bc
            ld a,(px_)
            ld b,c
            call mul8
            ld a,(gx)
            add a,e
            ld e,a
            ld a,(gy)
            ld d,a
            push de
            ld a,(ph)
            ld b,a
            ld a,(py_)
            call mul8
            pop hl
            ld a,h
            add a,e
            ld b,a
            ex de,hl
            call vline
            pop bc
.vn:        inc c
            ld a,(pw)
            cp c
            jr nc,.vl
            ld c,0                  ; vízszintes vonalak
.hl:        ld a,c
            or a
            jr z,.h
            ld a,(ph)
            cp c
            jr z,.h
            ld a,c
.n5:        sub 5
            jr z,.h
            jr nc,.n5
            jr .hn
.h:         push bc
            ld a,(py_)
            ld b,c
            call mul8
            ld a,(gy)
            add a,e
            ld d,a
            push de
            ld a,(pw)
            ld b,a
            ld a,(px_)
            call mul8
            ld a,e
            inc a
            ld b,a
            pop de
            ld a,(gx)
            ld e,a
            call hline
            pop bc
.hn:        inc c
            ld a,(ph)
            cp c
            jr nc,.hl
            ; a cellák
            ld c,0
.cy:        ld b,0
.cx:        push bc
            call draw_cell
            pop bc
            inc b
            ld a,(pw)
            cp b
            jr nz,.cx
            inc c
            ld a,(ph)
            cp c
            jr nz,.cy
            ; a kis kép kerete
            ld a,(ths)
            or a
            jr z,.nt
            call draw_thumb
.nt:        ; segítő számok és ellenőrzés
            call check_all
            jp draw_status

; felső sáv: név balra, méret és szint jobbra
draw_top:   ld a,C_YEL
            ld c,C_BLUE
            call set_text_col
            ld a,3
            ld (tx),a
            ld a,1
            ld (ty),a
            ld hl,(name_ptr)
            call draw_str
            ; "15x15  Szint: 12"
            ld de,STRBUF+32
            ld a,(pw)
            ld l,a
            ld h,0
            push de
            call num_str
            pop de
            call str_cat
            ld a,'x'
            ld (de),a
            inc de
            push de
            ld a,(ph)
            ld l,a
            ld h,0
            call num_str
            pop de
            call str_cat
            ld a,(level)
            or a
            jr z,.nolev
            push de
            ld hl,T_SZINT
            pop de
            call str_cat
            push de
            ld a,(level)
            ld l,a
            ld h,0
            call num_str
            pop de
            call str_cat
.nolev:     ld hl,STRBUF+32
            call str_width
            ld b,a
            ld a,253
            sub b
            ld (tx),a
            ld a,C_WHITE
            ld c,C_BLUE
            call set_text_col
            ld hl,STRBUF+32
            jp draw_str
T_SZINT:    db "   Szint: ",0

; alsó sáv: X, Y, lépésszám, visszalépések, idő
draw_status:
            ld de,STRBUF
            ld hl,T_X
            call str_cat
            ld a,(cur_x)
            inc a
            call two_sp
            ld hl,T_Y
            call str_cat
            ld a,(cur_y)
            inc a
            call two_sp
            ld hl,T_STEP
            call str_cat
            push de
            ld hl,(steps)
            call num_str
            pop de
            call str_cat
            ld hl,T_UNDO
            call str_cat
            push de
            ld a,(undo_cnt)
            ld l,a
            ld h,0
            call num_str
            pop de
            call str_cat
            ld a,' '
            ld (de),a
            inc de
            ld (de),a
            inc de
            ld (de),a
            inc de
            xor a
            ld (de),a
            ld a,C_WHITE
            ld c,C_BLUE
            call set_text_col
            ld a,3
            ld (tx),a
            ld a,230
            ld (ty),a
            ld hl,STRBUF
            call draw_str
            ; idő jobbra
draw_time:  ld hl,(seconds)
            ld (shown_sec),hl
            ; perc = sec / 60
            ld c,0
            ld de,60
.m:         or a
            sbc hl,de
            jr c,.md
            inc c
            jr .m
.md:        add hl,de
            ld a,c
            cp 100
            jr c,.mm
            ld a,99
.mm:        ld b,l
            ld de,STRBUF+48
            push bc
            call two_dig
            pop bc
            ld a,':'
            ld (de),a
            inc de
            ld a,b
            call two_dig
            xor a
            ld (de),a
            ld a,C_YEL
            ld c,C_BLUE
            call set_text_col
            ld a,253-30
            ld (tx),a
            ld a,230
            ld (ty),a
            ld hl,STRBUF+48
            jp draw_str
T_X:        db "X:",0
T_Y:        db "Y:",0
T_STEP:     db "Lépés: ",0
T_UNDO:     db "  Vissza: ",0

; A (1..99) két helyen, szóközzel kiegészítve, utána két szóköz
two_sp:     cp 10
            jr nc,.two
            push af
            ld a,' '
            ld (de),a
            inc de
            pop af
            add a,'0'
            ld (de),a
            inc de
            jr .sp
.two:       call two_dig
.sp:        ld a,' '
            ld (de),a
            inc de
            ld (de),a
            inc de
            xor a
            ld (de),a
            ret

; B = x, C = y: a cella kirajzolása az állapota szerint
draw_cell:  call cell_state
            ld (cstate),a
            ; háttér
            call cell_pos           ; E = x, D = y
            push de
            ld a,(cstate)
            cp 1
            ld a,C_BLUE
            jr nz,.f
            ld a,C_YEL
.f:         call set_color
            ld a,(px_)
            dec a
            ld b,a
            ld a,(py_)
            dec a
            ld c,a
            pop de
            push de
            call fill_rect
            pop de
            ld a,(cstate)
            cp 2
            ret nz
            ; X: két átló, 1 képpont margóval
            ld a,C_WHITE
            call set_color
            ld a,e
            inc a
            ld (lx0),a
            ld a,d
            inc a
            ld (ly0),a
            ld a,(px_)
            sub 3
            add a,e
            ld (lx1),a
            ld a,(py_)
            sub 3
            add a,d
            ld (ly1),a
            push de
            call line
            pop de
            ld a,(px_)
            sub 3
            add a,e
            ld (lx0),a
            ld a,d
            inc a
            ld (ly0),a
            ld a,e
            inc a
            ld (lx1),a
            ld a,(py_)
            sub 3
            add a,d
            ld (ly1),a
            jp line

; a megoldás szerinti kirajzolás (segítségnél): B = x, C = y
draw_cell_sol:
            call cell_pos
            push de
            call sol_ptr
            ld a,(hl)
            or a
            ld a,C_BLUE
            jr z,.f
            ld a,C_YEL
.f:         call set_color
            ld a,(px_)
            dec a
            ld b,a
            ld a,(py_)
            dec a
            ld c,a
            pop de
            jp fill_rect

; B = x, C = y -> E = bal, D = felső belső képpont
cell_pos:   push hl
            ld hl,COLX
            ld a,l
            add a,b
            ld l,a
            ld e,(hl)
            ld hl,ROWY
            ld a,l
            add a,c
            ld l,a
            ld d,(hl)
            pop hl
            ret
; B = x, C = y -> HL = ST + y*16 + x, A = állapot
cell_state: call st_ptr
            ld a,(hl)
            ret
st_ptr:     ld a,c
            add a,a
            add a,a
            add a,a
            add a,a
            add a,b
            ld l,a
            ld h,ST/256
            ret
sol_ptr:    call st_ptr
            ld h,SOL/256
            ret

; a kis kép: keret és tartalom
draw_thumb: ld a,C_WHITE
            call set_color
            ld a,(pw)
            ld b,a
            ld a,(ths)
            call mul8
            ld a,e
            add a,2
            ld (cw_),a              ; a keret szélessége
            ld a,(ph)
            ld b,a
            ld a,(ths)
            call mul8
            ld a,e
            add a,2
            ld (ch_),a              ; a keret magassága
            ld a,(thx)
            dec a
            ld e,a
            ld a,(thy)
            dec a
            ld d,a
            push de
            ld a,(cw_)
            ld b,a
            call hline              ; fent
            pop de
            push de
            ld a,(ch_)
            dec a
            add a,d
            ld d,a
            ld a,(cw_)
            ld b,a
            call hline              ; lent
            pop de
            push de
            ld a,(ch_)
            ld c,a
            ld b,1
            call fill_rect          ; bal
            pop de
            ld a,(cw_)
            dec a
            add a,e
            ld e,a
            ld a,(ch_)
            ld c,a
            ld b,1
            call fill_rect          ; jobb
            ; a tartalom
            ld c,0
.y:         ld b,0
.x:         push bc
            call thumb_cell
            pop bc
            inc b
            ld a,(pw)
            cp b
            jr nz,.x
            inc c
            ld a,(ph)
            cp c
            jr nz,.y
            ret

; a kis kép egy pontja: B = x, C = y (sárga, ha kitöltött; különben kék)
thumb_cell: ld a,(ths)
            or a
            ret z
            call cell_state
            cp 1
            ld a,C_YEL
            jr z,thumb_put
            ld a,C_BLUE
; A = szín, B = x, C = y
thumb_put:  call set_color
            ld a,(ths)
            push af
            push bc
            ld a,(ths)
            call mul8               ; DE = x*s
            ld a,(thx)
            add a,e
            pop bc
            push af
            ld b,c
            ld a,(ths)
            call mul8
            ld a,(thy)
            add a,e
            ld d,a
            pop af
            ld e,a
            pop af
            ld b,a
            ld c,a
            jp fill_rect

; ============================================================================
; a segítő számok és az ellenőrzés
; ============================================================================
; A = szám (0..15), (cx_, cy_) = bal felső pont, szín: cpat
draw_clue:  ld l,a
            ld h,0
            add hl,hl
            add hl,hl
            add hl,hl               ; *8
            ld de,CLUEFONT+1
            add hl,de
            ld b,7
            ld a,(cy_)
            ld d,a
.r:         push bc
            push de
            ld a,(hl)
            inc hl
            push hl
            ld (gbits),a
            ld a,(cx_)
            ld e,a
            call pixaddr
            ld b,7
.c:         ld a,(gbits)
            add a,a
            ld (gbits),a
            jr nc,.n
            push bc
            call putpix
            pop bc
.n:         rrc c
            jr nc,.n2
            inc hl
.n2:        djnz .c
            pop hl
            pop de
            pop bc
            inc d
            djnz .r
            ret
; A = szám -> A = szélesség
clue_width: ld l,a
            ld h,0
            add hl,hl
            add hl,hl
            add hl,hl
            ld de,CLUEFONT
            add hl,de
            ld a,(hl)
            ret

; a C. sor ellenőrzése és a számok színezése
check_row:  push bc
            ld a,c
            add a,a
            add a,a
            add a,a
            add a,a
            ld l,a
            ld h,ST/256
            ld de,1
            ld a,(pw)
            ld b,a
            call calc_runs
            pop bc
            or a
            jr nz,.h
            ld (RUNBUF),a           ; nincs futam: "0"
            inc a
.h:         ld (nrun),a
            ld b,0
            ld hl,RCNT
            add hl,bc
            ld a,(hl)
            ld (ncl),a
            ld e,a
            ld a,(nrun)
            cp e
            ld a,1
            jr z,.eq
            xor a
.eq:        ld (lineok),a
            ld b,0                  ; j
.j:         push bc
            ; a j. szám
            ld a,c
            add a,a
            add a,a
            add a,a
            add a,b
            ld e,a
            ld d,RCLUE/256
            ld a,RCLUE & 255
            add a,e
            ld e,a
            ld a,(de)
            ld (clv),a
            ; egyezik-e
            ld a,(nrun)
            dec a
            cp b
            jr c,.bad
            ld hl,RUNBUF
            ld a,l
            add a,b
            ld l,a
            ld a,(clv)
            cp (hl)
            ld a,C_BLUE
            jr z,.col
.bad:       xor a
            ld (lineok),a
            ld a,C_WHITE
.col:       call set_color
            ; helye: a k. hely jobbról, k = ncl-1-j
            ld a,(ncl)
            dec a
            sub b
            inc a                   ; k+1
            ld b,a
            ld a,9
            call mul8
            ld a,(gx)
            dec a
            sub e                   ; a hely bal széle
            push af
            ld a,(clv)
            call clue_width
            ld b,a
            ld a,8
            sub b
            srl a
            ld b,a
            pop af
            add a,b
            ld (cx_),a
            pop bc
            push bc
            ld hl,ROWY
            ld a,l
            add a,c
            ld l,a
            ld a,(py_)
            sub 8
            srl a
            add a,(hl)
            ld (cy_),a
            ld a,(clv)
            call draw_clue
            pop bc
            inc b
            ld a,(ncl)
            cp b
            jr nz,.j
            ld b,0
            ld hl,RDONE
            add hl,bc
            ld a,(lineok)
            ld (hl),a
            ret

; a B. oszlop ellenőrzése
check_col:  push bc
            ld l,b
            ld h,ST/256
            ld de,16
            ld a,(ph)
            ld c,a
            ld a,b
            ld b,c
            call calc_runs
            pop bc
            or a
            jr nz,.h
            ld (RUNBUF),a
            inc a
.h:         ld (nrun),a
            ld c,b                  ; C = oszlop
            ld b,0
            ld hl,CCNT
            add hl,bc
            ld a,(hl)
            ld (ncl),a
            ld e,a
            ld a,(nrun)
            cp e
            ld a,1
            jr z,.eq
            xor a
.eq:        ld (lineok),a
            ld b,0
.j:         push bc
            ld a,c
            add a,a
            add a,a
            add a,a
            add a,b
            ld e,a
            ld d,CCLUE/256
            ld a,CCLUE & 255
            add a,e
            ld e,a
            ld a,(de)
            ld (clv),a
            ld a,(nrun)
            dec a
            cp b
            jr c,.bad
            ld hl,RUNBUF
            ld a,l
            add a,b
            ld l,a
            ld a,(clv)
            cp (hl)
            ld a,C_BLUE
            jr z,.col
.bad:       xor a
            ld (lineok),a
            ld a,C_WHITE
.col:       call set_color
            ld a,(ncl)
            dec a
            sub b
            inc a
            ld b,a
            ld a,8
            call mul8
            ld a,(gy)
            sub e                   ; a hely teteje
            ld (cy_),a
            pop bc
            push bc
            ld hl,COLX
            ld a,l
            add a,c
            ld l,a
            ld a,(hl)
            push af
            ld a,(clv)
            call clue_width
            ld b,a
            ld a,(px_)
            dec a
            sub b
            srl a
            ld b,a
            pop af
            add a,b
            ld (cx_),a
            ld a,(clv)
            call draw_clue
            pop bc
            inc b
            ld a,(ncl)
            cp b
            jr nz,.j
            ld b,0
            ld hl,CDONE
            add hl,bc
            ld a,(lineok)
            ld (hl),a
            ret

check_all:  ld c,0
.r:         push bc
            call check_row
            pop bc
            inc c
            ld a,(ph)
            cp c
            jr nz,.r
            ld b,0
.c:         push bc
            call check_col
            pop bc
            inc b
            ld a,(pw)
            cp b
            jr nz,.c
            ret

; kész-e minden sor és oszlop? Z = igen
all_done:   ld hl,RDONE
            ld a,(ph)
            ld b,a
.r:         ld a,(hl)
            or a
            jr z,.no
            inc hl
            djnz .r
            ld hl,CDONE
            ld a,(pw)
            ld b,a
.c:         ld a,(hl)
            or a
            jr z,.no
            inc hl
            djnz .c
            xor a
            ret
.no:        or 1
            ret

; ============================================================================
; a kurzor (villogó XOR-alakzat a cellában)
; ============================================================================
cursor_toggle:
            ld a,(cur_vis)
            xor 1
            ld (cur_vis),a
cursor_draw:
            ld a,(cur_x)
            ld b,a
            ld a,(cur_y)
            ld c,a
            call cell_pos           ; E, D = bal felső
            ld a,(px_)
            dec a
            ld (cw_),a
            ld a,(py_)
            dec a
            ld (ch_),a
            ld a,(cur_shape)
            or a
            jr z,.frame
            dec a
            jr z,.thick
            dec a
            jr z,.plus
            dec a
            jp z,.dot
            dec a
            jp z,.corner
            ; 5: az egész cella
            ld a,(cw_)
            ld b,a
            ld a,(ch_)
            ld c,a
            jp xor_rect
.thick:     push de
            call .fr
            pop de
            inc e
            inc d
            ld a,(cw_)
            sub 2
            ld (cw_),a
            ld a,(ch_)
            sub 2
            ld (ch_),a
.frame:
.fr:        ; keret: fent, lent, bal, jobb
            ld a,(cw_)
            ld b,a
            push de
            call hline_xor
            pop de
            push de
            ld a,(ch_)
            dec a
            add a,d
            ld d,a
            ld a,(cw_)
            ld b,a
            call hline_xor
            pop de
            inc d
            ld a,(ch_)
            sub 2
            ld c,a
            ld b,1
            push de
            push bc
            call xor_rect
            pop bc
            pop de
            ld a,(cw_)
            dec a
            add a,e
            ld e,a
            jp xor_rect
.plus:      ; vízszintes és függőleges szár középen
            push de
            ld a,(ch_)
            srl a
            add a,d
            ld d,a
            ld a,(cw_)
            ld b,a
            call hline_xor
            pop de
            ld a,(cw_)
            srl a
            add a,e
            ld e,a
            ld a,(ch_)
            ld c,a
            srl a
            ld b,a
            push de
            push bc
            ld c,b                  ; felső fél
            ld b,1
            call xor_rect
            pop bc
            pop de
            ld a,d
            add a,b
            inc a
            ld d,a
            ld a,c
            sub b
            dec a
            ld c,a
            ld b,1
            jp xor_rect
.dot:       ; kis négyzet középen (a cella fele)
            ld a,(cw_)
            srl a
            ld b,a                  ; szélesség
            ld a,(cw_)
            sub b
            srl a
            add a,e
            ld e,a
            ld a,(ch_)
            srl a
            ld c,a                  ; magasság
            ld a,(ch_)
            sub c
            srl a
            add a,d
            ld d,a
            jp xor_rect
.corner:    ; a négy sarok (3 képpontos szárak)
            push de
            ld b,3
            call hline_xor          ; bal felső vízszintes
            pop de
            push de
            ld a,(cw_)
            sub 3
            add a,e
            ld e,a
            ld b,3
            call hline_xor
            pop de
            push de
            ld a,(ch_)
            dec a
            add a,d
            ld d,a
            push de
            ld b,3
            call hline_xor
            pop de
            ld a,(cw_)
            sub 3
            add a,e
            ld e,a
            ld b,3
            call hline_xor
            pop de
            ; függőleges szárak (2 képpont, a sarokpont nélkül)
            push de
            inc d
            ld bc,0102h
            push de
            call xor_rect
            pop de
            ld a,(cw_)
            dec a
            add a,e
            ld e,a
            ld bc,0102h
            call xor_rect
            pop de
            ld a,(ch_)
            sub 3
            add a,d
            ld d,a
            push de
            ld bc,0102h
            call xor_rect
            pop de
            ld a,(cw_)
            dec a
            add a,e
            ld e,a
            ld bc,0102h
            jp xor_rect

cursor_hide:
            ld a,(cur_vis)
            or a
            ret z
            jp cursor_toggle
cursor_show:
            ld a,(cur_vis)
            or a
            ret nz
            xor a
            ld (blink),a
            jp cursor_toggle

; ============================================================================
; a játék
; ============================================================================
game:       call menu_wipe
            call snd_stop
            call calc_clues
            call layout
            ; az üres sorokat / oszlopokat X-szel jelöljük (mint az eredeti)
            ld c,0
.zr:        ld a,c
            add a,a
            add a,a
            add a,a
            ld e,a
            ld d,RCLUE/256
            ld a,(de)
            or a
            jr nz,.zrn
            ld b,0
.zrx:       call st_ptr
            ld (hl),2
            inc b
            ld a,(pw)
            cp b
            jr nz,.zrx
.zrn:       inc c
            ld a,(ph)
            cp c
            jr nz,.zr
            ld b,0
.zc:        ld a,b
            add a,a
            add a,a
            add a,a
            add a,CCLUE & 255
            ld e,a
            ld d,CCLUE/256
            ld a,(de)
            or a
            jr nz,.zcn
            ld c,0
.zcx:       call st_ptr
            ld (hl),2
            inc c
            ld a,(ph)
            cp c
            jr nz,.zcx
.zcn:       inc b
            ld a,(pw)
            cp b
            jr nz,.zc
            xor a
            ld (cur_x),a
            ld (cur_y),a
            ld (cur_vis),a
            ld (undo_cnt),a
            ld (undo_head),a
            ld hl,0
            ld (steps),hl
            ld (seconds),hl
            ld (tick50),a
            call draw_board
            call wait_release
            ld a,1
            ld (timer_on),a
            call cursor_show
            ; ---- főciklus ----
.loop:      halt
            call poll_keys
            ld hl,blink
            inc (hl)
            ld a,(hl)
            and 0Fh
            call z,cursor_toggle
            ld hl,(seconds)
            ld de,(shown_sec)
            or a
            sbc hl,de
            call nz,draw_time
            ; ESC: vissza a menübe
            KEYTEST 7,08h
            jp nz,game_quit
            call dir_repeat
            or a
            call nz,move_cursor
            ; mező váltása: szóköz, tűz
            KEYTEST 7,20h
            jr nz,.fire
            ld a,(KNEW+8)
            ld b,a
            ld a,(KNEW+9)
            or b
            and 08h
            jr z,.nf
.fire:      call act_fire
            jr .after
.nf:        KEYTEST 6,04h           ; x
            jr nz,.x
            ld a,(KNEW+8)
            ld b,a
            ld a,(KNEW+9)
            or b
            and 10h                 ; ACC
            jr z,.nx
.x:         call act_x
            jr .after
.nx:        KEYTEST 6,02h           ; c
            jr z,.nc
            call act_clear
            jr .after
.nc:        KEYTEST 3,80h           ; u
            jr z,.nu
            call act_undo
            jr .after
.nu:        KEYTEST 4,10h           ; h
            jr z,.nh
            call hint_col
            jp .loop
.nh:        KEYTEST 5,80h           ; j
            jr z,.nj
            call hint_row
            jp .loop
.nj:        KEYTEST 3,08h           ; ő
            jr z,.no
            call hint_all
            jp .loop
.no:        call digit_key
            jp c,.loop
            cp 6
            jp nc,.loop
            push af
            call cursor_hide
            pop af
            ld (cur_shape),a
            call cursor_show
            jp .loop
.after:     call all_done
            jp nz,.loop
            jp win

game_quit:  xor a
            ld (timer_on),a
            ret                     ; vissza a menü ciklusába

; A = irányok (b0 fel, b1 le, b2 bal, b3 jobb)
move_cursor:
            push af
            call cursor_hide
            pop af
            ld c,a
            ld hl,cur_y
            bit 0,c
            jr z,.n0
            ld a,(hl)
            dec a
            jp p,.s0
            ld a,(ph)
            dec a
.s0:        ld (hl),a
.n0:        bit 1,c
            jr z,.n1
            ld a,(ph)
            ld b,a
            ld a,(hl)
            inc a
            cp b
            jr c,.s1
            xor a
.s1:        ld (hl),a
.n1:        ld hl,cur_x
            bit 2,c
            jr z,.n2
            ld a,(hl)
            dec a
            jp p,.s2
            ld a,(pw)
            dec a
.s2:        ld (hl),a
.n2:        bit 3,c
            jr z,.n3
            ld a,(pw)
            ld b,a
            ld a,(hl)
            inc a
            cp b
            jr c,.s3
            xor a
.s3:        ld (hl),a
.n3:        call cursor_show
            jp draw_status

; ---- a mező módosítása: A = új érték (a kurzor cellájában) ------------------
set_cell:   ld (newv),a
            ld a,(cur_x)
            ld b,a
            ld a,(cur_y)
            ld c,a
            call st_ptr
            ld a,(newv)
            cp (hl)
            ret z                   ; nincs változás
            ld (hl),a
            ; visszalépés-tár: x, y, előző érték
            ld a,(undo_head)
            ld l,a
            ld h,0
            ld e,l
            ld d,h
            add hl,hl
            add hl,de
            ld de,UNDOBUF
            add hl,de
            ld (hl),b
            inc hl
            ld (hl),c
            inc hl
            ld a,(prevv)
            ld (hl),a
            ld hl,undo_head
            inc (hl)
            ld a,(undo_cnt)
            inc a
            jr z,.full
            ld (undo_cnt),a
.full:      ld hl,(steps)
            inc hl
            ld (steps),hl
            jp cell_changed

; a kurzor cellája: B = x, C = y; újrarajzolás, ellenőrzés
cell_changed:
            push bc
            call cursor_hide
            pop bc
            push bc
            call draw_cell
            pop bc
            push bc
            call thumb_cell
            pop bc
            push bc
            call check_row
            pop bc
            call check_col
            call cursor_show
            jp draw_status

; az aktuális cella értéke -> prevv, A
get_cur:    ld a,(cur_x)
            ld b,a
            ld a,(cur_y)
            ld c,a
            call st_ptr
            ld a,(hl)
            ld (prevv),a
            ret

act_fire:   call get_cur            ; 0 -> 1 -> 2 -> 0
            inc a
            cp 3
            jr c,.s
            xor a
.s:         jp set_cell
act_x:      call get_cur
            ld a,2
            jp set_cell
act_clear:  call get_cur
            xor a
            jp set_cell

act_undo:   ld a,(undo_cnt)
            or a
            ret z
            dec a
            ld (undo_cnt),a
            ld hl,undo_head
            dec (hl)
            ld a,(hl)
            ld l,a
            ld h,0
            ld e,l
            ld d,h
            add hl,hl
            add hl,de
            ld de,UNDOBUF
            add hl,de
            ld b,(hl)
            inc hl
            ld c,(hl)
            inc hl
            ld a,(hl)
            push bc
            push af
            call cursor_hide
            pop af
            pop bc
            push bc
            push af
            call st_ptr
            pop af
            ld (hl),a
            pop bc
            ld a,b                  ; a kurzor a visszaállított cellára ugrik
            ld (cur_x),a
            ld a,c
            ld (cur_y),a
            jp cell_changed

; ---- segítség ---------------------------------------------------------------
; h: a kurzor oszlopának megoldása egy hang idejére
hint_col:   call cursor_hide
            ld a,(cur_x)
            ld b,a
            ld c,0
.s:         push bc
            call draw_cell_sol
            pop bc
            inc c
            ld a,(ph)
            cp c
            jr nz,.s
            ld hl,SEQ_H
            call play_seq
            call wait_seq
            ld a,(cur_x)
            ld b,a
            ld c,0
.r:         push bc
            call draw_cell
            pop bc
            inc c
            ld a,(ph)
            cp c
            jr nz,.r
            jp cursor_show
; j: a kurzor sorának megoldása
hint_row:   call cursor_hide
            ld a,(cur_y)
            ld c,a
            ld b,0
.s:         push bc
            call draw_cell_sol
            pop bc
            inc b
            ld a,(pw)
            cp b
            jr nz,.s
            ld hl,SEQ_J
            call play_seq
            call wait_seq
            ld a,(cur_y)
            ld c,a
            ld b,0
.r:         push bc
            call draw_cell
            pop bc
            inc b
            ld a,(pw)
            cp b
            jr nz,.r
            jp cursor_show
; ő: a megoldás a kis képen, cellánként egy hanggal (mint a BASIC 2700)
hint_all:   ld a,(ths)
            or a
            ret z
            ld b,0
.x:         ld c,0
.y:         push bc
            call sol_ptr
            ld a,(hl)
            or a
            ld de,3000
            ld a,C_BLUE
            jr z,.p
            ld de,4000
            ld a,C_YEL
.p:         push de
            call thumb_put
            pop de
            call tone_pitch
            ld a,12
            call tone_vol
            halt
            pop bc
            inc c
            ld a,(ph)
            cp c
            jr nz,.y
            inc b
            ld a,(pw)
            cp b
            jr nz,.x
            jp snd_off

; ============================================================================
; győzelem
; ============================================================================
win:        xor a
            ld (timer_on),a
            call cursor_hide
            ld hl,SEQ_WIN
            call play_seq
            ld a,0A8h               ; sárga keret (mint az eredetiben)
            out (0),a
            ; a középső rész törlése, a kész kép nagyban
            ld d,11
            ld c,229-11
            xor a
            call clear_rows
            ld a,C_YEL
            ld c,0FFh
            call set_text_col
            ld hl,T_WIN1
            ld d,16
            call draw_center
            ; cellaméret: sy = 120/ph (legfeljebb 24), sx = sy*7/8
            ld a,(ph)
            ld b,a
            ld a,120
            ld c,0
.dv:        sub b
            jr c,.dd
            inc c
            jr .dv
.dd:        ld a,c
            cp 24
            jr c,.d1
            ld a,24
.d1:        ld (wsy),a
            ld b,a
            add a,a
            add a,a
            add a,a
            sub b                   ; *7
            srl a
            srl a
            srl a
            jr nz,.d2
            inc a
.d2:        ld (wsx),a
            ld a,(pw)
            ld b,a
            ld a,(wsx)
            call mul8
            ld a,e
            ld (cw_),a              ; a kép szélessége
            ld a,(ph)
            ld b,a
            ld a,(wsy)
            call mul8
            ld a,e
            ld (ch_),a
            ld a,(cw_)
            ld b,a
            xor a
            sub b
            srl a
            ld (thx),a
            ld a,(ch_)
            ld b,a
            ld a,120
            sub b
            srl a
            add a,32
            ld (thy),a
            ; keret
            ld a,C_WHITE
            call set_color
            ld a,(thx)
            sub 3
            ld e,a
            ld a,(thy)
            sub 3
            ld d,a
            ld a,(cw_)
            add a,6
            ld b,a
            ld a,(ch_)
            add a,6
            ld c,a
            call fill_rect
            ld a,C_BG
            call set_color
            ld a,(thx)
            sub 2
            ld e,a
            ld a,(thy)
            sub 2
            ld d,a
            ld a,(cw_)
            add a,4
            ld b,a
            ld a,(ch_)
            add a,4
            ld c,a
            call fill_rect
            ld a,C_YEL
            call set_color
            ld c,0
.py:        ld b,0
.px:        push bc
            call sol_ptr
            ld a,(hl)
            or a
            jr z,.pn
            pop bc
            push bc
            ld a,(wsx)
            call mul8
            ld a,(thx)
            add a,e
            ld l,a
            ld b,c
            ld a,(wsy)
            call mul8
            ld a,(thy)
            add a,e
            ld d,a
            ld e,l
            ld a,(wsx)
            ld b,a
            ld a,(wsy)
            ld c,a
            call fill_rect
.pn:        pop bc
            inc b
            ld a,(pw)
            cp b
            jr nz,.px
            inc c
            ld a,(ph)
            cp c
            jr nz,.py
            ld a,C_WHITE
            ld c,0FFh
            call set_text_col
            ; idő
            ld hl,(seconds)
            ld c,0
            ld de,60
.m:         or a
            sbc hl,de
            jr c,.md
            inc c
            jr .m
.md:        add hl,de
            ld a,l
            ld (wsec),a
            ld a,c
            ld (wmin),a
            ld de,STRBUF
            ld hl,T_TIME
            call str_cat
            push de
            ld a,(wmin)
            ld l,a
            ld h,0
            call num_str
            pop de
            call str_cat
            ld hl,T_MIN
            call str_cat
            push de
            ld a,(wsec)
            ld l,a
            ld h,0
            call num_str
            pop de
            call str_cat
            ld hl,T_SEC
            call str_cat
            ld hl,STRBUF
            ld d,164
            call draw_center
            ld de,STRBUF
            ld hl,T_STEPS
            call str_cat
            push de
            ld hl,(steps)
            call num_str
            pop de
            call str_cat
            ld hl,STRBUF
            ld d,177
            call draw_center
            ld a,(level)
            or a
            jr z,.nl
            ld de,STRBUF
            ld hl,T_LEVEL
            call str_cat
            push de
            ld a,(level)
            ld l,a
            ld h,0
            call num_str
            pop de
            call str_cat
            ld hl,STRBUF
            ld d,190
            call draw_center
.nl:        ld a,C_YEL
            ld c,0FFh
            call set_text_col
            ld hl,T_CONT
            ld d,210
            call draw_center
            call wait_seq
            call wait_release
.k:         halt
            call poll_keys
            KEYTEST 7,20h
            jr nz,.x
            KEYTEST 7,08h
            jr nz,.x
            ld a,(KNEW+8)
            ld b,a
            ld a,(KNEW+9)
            or b
            and 08h
            jr z,.k
.x:         ret
T_WIN1:     db "Sikerült kirakni! Gratulálok!",0
T_TIME:     db "IDŐ: ",0
T_MIN:      db " perc ",0
T_SEC:      db " másodperc",0
T_STEPS:    db "LÉPÉSSZÁM: ",0
T_LEVEL:    db "SZINT SZÁMA: ",0

; ============================================================================
; adatok
; ============================================================================
            include "font.inc"
            include "music.inc"
            include "logo.inc"
            include "puzzles.inc"

prog_end:
            assert prog_end < 8000h, "a program nem fér el a 0-1. lapon"
            savebin "NONOGRAM2026.CAS", cas_hdr, prog_end - cas_hdr

; ---- változók (a 0. lapon, nem kerülnek a fájlba) -----------------------------
            org VARS
m03:        db 0
m05:        db 0
m06:        db 0
frames:     dw 0
seconds:    dw 0
shown_sec:  dw 0
tick50:     db 0
timer_on:   db 0
KB:         ds 10
KOLD:       ds 10
KNEW:       ds 10
dir_last:   db 0
dir_cnt:    db 0
seed:       dw 0
snd_on:     db 0
env_pos:    db 0
snd_gap:    db 0
seq_ptr:    dw 0
seq_start:  dw 0
cpat:       db 0
tx:         db 0
ty:         db 0
gy_:        db 0
gbits:      db 0
dc_rows:    db 0
dc_s:       db 0
dc_n:       db 0
tfg:        db 0
tfgp:       db 0
tbg:        db 0
tbgp:       db 0
dtmp:       db 0
xormode:    db 0
star_c:     db 0
star_d:     db 0
lx0:        db 0
ly0:        db 0
lx1:        db 0
ly1:        db 0
ldx:        db 0
ldy:        db 0
lsx:        db 0
lsy:        db 0
lerr:       dw 0
scr_ptr:    dw 0
scr_col:    db 0
level:      db 0
difficulty: db 0
maxlevel:   db 0
innum:      db 0
indig:      db 0
pw:         db 0
ph:         db 0
name_ptr:   dw 0
rmax:       db 0
rspace:     db 0
gridh:      db 0
tw_:        db 0
th_:        db 0
cmax:       db 0
rcw:        db 0
cch:        db 0
py_:        db 0
px_:        db 0
totw:       db 0
toth:       db 0
gx:         db 0
gy:         db 0
cornx:      db 0
corny:      db 0
ths:        db 0
thx:        db 0
thy:        db 0
thumb_dirty: db 0
cstate:     db 0
cx_:        db 0
cy_:        db 0
nrun:       db 0
ncl:        db 0
clv:        db 0
lineok:     db 0
cur_x:      db 0
cur_y:      db 0
cur_vis:    db 0
cur_shape:  db 0
blink:      db 0
cw_:        db 0
ch_:        db 0
undo_cnt:   db 0
undo_head:  db 0
steps:      dw 0
newv:       db 0
prevv:      db 0
wmin:       db 0
wsx:        db 0
wsy:        db 0
wsec:       db 0
            assert $ <= SOL, "túl sok változó"

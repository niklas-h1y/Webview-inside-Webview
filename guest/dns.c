/* Minimal bounded DNS wire codec for the freestanding guest.
 * This module builds recursive A/IN queries and validates A answers.
 * It does not open sockets or perform DNS transport itself.
 */
#include "include/dns.h"

static u16 read_be16(const u8 *p) { return (u16)(((u16)p[0] << 8) | p[1]); }
static void write_be16(u8 *p, u16 v) { p[0]=(u8)(v>>8); p[1]=(u8)v; }

static int valid_name(const char *name, u32 *length)
{
    u32 n=0, label=0;
    if (!name || !*name) return 0;
    while (name[n]) {
        unsigned char c=(unsigned char)name[n];
        if (c=='.') {
            if (!label || label>63) return 0;
            label=0;
        } else {
            if (c<=32 || c>=127 || c=='/' || c=='\\') return 0;
            ++label;
            if (label>63) return 0;
        }
        if (++n>253) return 0;
    }
    if (!label) return 0;
    *length=n;
    return 1;
}

int wos_dns_build_a_query(const char *name, u16 id, u8 *out, u32 capacity)
{
    u32 n, pos=12, start=0;
    if (!out || !valid_name(name,&n) || capacity<12) return -1;
    for (u32 i=0;i<12;i++) out[i]=0;
    write_be16(out,id);
    write_be16(out+2,0x0100); /* RD */
    write_be16(out+4,1);      /* QDCOUNT */
    for (u32 i=0;i<=n;i++) {
        if (name[i]=='.' || name[i]=='\0') {
            u32 label=i-start;
            if (pos+1+label+5>capacity) return -2;
            out[pos++]=(u8)label;
            for (u32 j=start;j<i;j++) {
                char c=name[j];
                if (c>='A' && c<='Z') c=(char)(c-'A'+'a');
                out[pos++]=(u8)c;
            }
            start=i+1;
        }
    }
    out[pos++]=0;
    write_be16(out+pos,1); pos+=2; /* A */
    write_be16(out+pos,1); pos+=2; /* IN */
    return (int)pos;
}

/* Expand a possibly compressed DNS name. Reject pointer loops, invalid
 * offsets, overlong labels, and names exceeding the DNS wire limit. */
static int decode_name(const u8 *msg,u32 length,u32 *offset,char *out,u32 outcap)
{
    u32 pos=*offset, consumed=0, written=0, jumps=0;
    int jumped=0;
    while (pos<length) {
        u8 c=msg[pos++];
        if ((c&0xc0)==0xc0) {
            u32 target;
            if (pos>=length) return -1;
            target=((u32)(c&0x3f)<<8)|msg[pos++];
            if (target>=length || ++jumps>16) return -1;
            if (!jumped) consumed=pos-*offset;
            jumped=1; pos=target; continue;
        }
        if (c&0xc0) return -1;
        if (c==0) {
            if (!jumped) consumed=pos-*offset;
            if (written==0) {
                if (outcap<2) return -1;
                out[written++]='.';
            }
            out[written]='\0';
            *offset+=consumed;
            return (int)written;
        }
        if (c>63 || pos+c>length) return -1;
        if (written && written+1>=outcap) return -1;
        if (written) out[written++]='.';
        if (written+c>=outcap || written+c>253) return -1;
        for (u32 i=0;i<c;i++) {
            u8 ch=msg[pos++];
            if (ch>='A' && ch<='Z') ch=(u8)(ch-'A'+'a');
            out[written++]=(char)ch;
        }
        if (jumped==0) consumed=pos-*offset;
    }
    return -1;
}

static int same_name(const char *a,const char *b)
{
    u32 i=0;
    while (a[i] && b[i]) {
        char x=a[i],y=b[i];
        if (x>='A'&&x<='Z') x=(char)(x-'A'+'a');
        if (y>='A'&&y<='Z') y=(char)(y-'A'+'a');
        if (x!=y) return 0;
        ++i;
    }
    return a[i]==b[i];
}

int wos_dns_parse_a_response(const u8 *msg,u32 length,u16 id,
                             const char *name,u32 *address)
{
    char decoded[256],question[256];
    u32 pos=12,nlen,qd,an;
    if (!msg || !address || !valid_name(name,&nlen) || length<12) return -1;
    (void)nlen;
    if (read_be16(msg)!=id) return -2;
    u16 flags=read_be16(msg+2);
    if (!(flags&0x8000) || (flags&0x7800)!=0 || (flags&0x0200)) return -3;
    if ((flags&0x000f)!=0) return -4;
    qd=read_be16(msg+4); an=read_be16(msg+6);
    if (qd!=1 || an>128) return -5;
    if (decode_name(msg,length,&pos,question,sizeof(question))<0) return -6;
    if (!same_name(question,name) || pos+4>length) return -7;
    if (read_be16(msg+pos)!=1 || read_be16(msg+pos+2)!=1) return -8;
    pos+=4;
    /* Skip authority/additional records after answer scan is not needed. */
    for (u32 i=0;i<an;i++) {
        if (decode_name(msg,length,&pos,decoded,sizeof(decoded))<0 || pos+10>length) return -9;
        u16 type=read_be16(msg+pos), cls=read_be16(msg+pos+2);
        u16 rdlen=read_be16(msg+pos+8);
        pos+=10;
        if (pos+rdlen>length) return -10;
        if (type==1 && cls==1 && rdlen==4 && same_name(decoded,name)) {
            *address=((u32)msg[pos]<<24)|((u32)msg[pos+1]<<16)|
                     ((u32)msg[pos+2]<<8)|msg[pos+3];
            return 0;
        }
        pos+=rdlen;
    }
    return -11;
}

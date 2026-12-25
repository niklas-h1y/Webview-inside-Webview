#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "../guest/include/dns.h"

int main(void)
{
    u8 query[512],response[512];
    int n=wos_dns_build_a_query("Example.COM",0x1234,query,sizeof(query));
    assert(n==29);
    assert(query[0]==0x12 && query[1]==0x34 && query[2]==1 && query[5]==1);
    assert(query[12]==7 && memcmp(query+13,"example",7)==0);
    assert(query[20]==3 && memcmp(query+21,"com",3)==0);
    assert(query[25]==0 && query[26]==0 && query[27]==0 && query[28]==1);
    assert(wos_dns_build_a_query("bad..name",1,query,sizeof(query))<0);
    assert(wos_dns_build_a_query("toolong",1,query,8)<0);

    /* One question and one compressed A answer for example.com. */
    memset(response,0,sizeof(response));
    response[0]=0x12; response[1]=0x34;
    response[2]=0x81; response[3]=0x80;
    response[5]=1; response[7]=1;
    memcpy(response+12,query+12,17);
    response[29]=0xc0; response[30]=0x0c;
    response[31]=0; response[32]=1; response[33]=0; response[34]=1;
    response[35]=0; response[36]=0; response[37]=0; response[38]=60;
    response[39]=0; response[40]=4;
    response[41]=93; response[42]=184; response[43]=216; response[44]=34;
    u32 address=0;
    assert(wos_dns_parse_a_response(response,45,0x1234,"example.com",&address)==0);
    assert(address==0x5db8d822u);
    assert(wos_dns_parse_a_response(response,45,0x9999,"example.com",&address)<0);
    response[3]=0x83; /* NXDOMAIN */
    assert(wos_dns_parse_a_response(response,45,0x1234,"example.com",&address)<0);
    response[3]=0x80;
    assert(wos_dns_parse_a_response(response,44,0x1234,"example.com",&address)<0);
    puts("DNS codec smoke tests passed");
    return 0;
}

#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "../guest/include/udp.h"

int main(void)
{
    const wos_u32 src = 0xC0000201u;
    const wos_u32 dst = 0xC6336402u;
    const wos_u8 payload[] = {0x12, 0x34, 0x56, 0x78, 0x9A};
    wos_u8 packet[64];
    wos_udp_datagram parsed;
    int length = wos_udp_build_ipv4(src, dst, 53000, 53,
                                    payload, sizeof(payload),
                                    packet, sizeof(packet));
    assert(length == 13);
    assert(packet[0] == 0xCF && packet[1] == 0x08);
    assert(packet[2] == 0 && packet[3] == 53);
    assert(wos_udp_parse_ipv4(packet, (wos_u32)length, src, dst,
                              &parsed) == 0);
    assert(parsed.source_port == 53000 && parsed.destination_port == 53);
    assert(parsed.payload_length == sizeof(payload));
    assert(memcmp(parsed.payload, payload, sizeof(payload)) == 0);

    packet[8] ^= 1;
    assert(wos_udp_parse_ipv4(packet, (wos_u32)length, src, dst,
                              &parsed) == -3);
    packet[8] ^= 1;
    assert(wos_udp_parse_ipv4(packet, 7, src, dst, &parsed) == -1);
    packet[4] = 0;
    packet[5] = 7;
    assert(wos_udp_parse_ipv4(packet, (wos_u32)length, src, dst,
                              &parsed) == -2);

    /* IPv4 permits a zero UDP checksum; length and bounds still apply. */
    packet[4] = 0;
    packet[5] = (wos_u8)length;
    packet[6] = packet[7] = 0;
    assert(wos_udp_parse_ipv4(packet, (wos_u32)length, src, dst,
                              &parsed) == 0);
    assert(wos_udp_build_ipv4(src, dst, 1, 2, payload, 5,
                              packet, 12) == -2);
    puts("UDP codec smoke tests passed");
    return 0;
}

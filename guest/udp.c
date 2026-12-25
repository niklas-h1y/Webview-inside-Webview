/* Bounded IPv4 UDP codec shared by the guest network stack and tests. */
#include "include/udp.h"

static wos_u16 read_be16(const wos_u8 *p)
{
    return (wos_u16)(((wos_u16)p[0] << 8) | p[1]);
}

static void write_be16(wos_u8 *p, wos_u16 value)
{
    p[0] = (wos_u8)(value >> 8);
    p[1] = (wos_u8)value;
}

static wos_u32 add_word(wos_u32 sum, wos_u16 word)
{
    sum += word;
    return (sum & 0xFFFFu) + (sum >> 16);
}

static wos_u16 finish_sum(wos_u32 sum)
{
    while (sum >> 16)
        sum = (sum & 0xFFFFu) + (sum >> 16);
    return (wos_u16)~sum;
}

static wos_u16 udp_checksum(wos_u32 source, wos_u32 destination,
                             const wos_u8 *udp, wos_u16 length)
{
    wos_u32 sum = 0;
    wos_u16 i;
    sum = add_word(sum, (wos_u16)(source >> 16));
    sum = add_word(sum, (wos_u16)source);
    sum = add_word(sum, (wos_u16)(destination >> 16));
    sum = add_word(sum, (wos_u16)destination);
    sum = add_word(sum, 17);
    sum = add_word(sum, length);
    for (i = 0; i + 1 < length; i = (wos_u16)(i + 2))
        sum = add_word(sum, read_be16(udp + i));
    if (i < length)
        sum = add_word(sum, (wos_u16)((wos_u16)udp[i] << 8));
    return finish_sum(sum);
}

int wos_udp_parse_ipv4(const wos_u8 *packet, wos_u32 packet_length,
                       wos_u32 source_ipv4, wos_u32 destination_ipv4,
                       wos_udp_datagram *out)
{
    wos_u16 length, checksum;
    if (!packet || !out || packet_length < 8)
        return -1;
    length = read_be16(packet + 4);
    if (length < 8 || length > packet_length)
        return -2;
    checksum = read_be16(packet + 6);
    if (checksum && udp_checksum(source_ipv4, destination_ipv4,
                                packet, length) != 0)
        return -3;
    out->source_port = read_be16(packet);
    out->destination_port = read_be16(packet + 2);
    out->payload = packet + 8;
    out->payload_length = (wos_u16)(length - 8);
    return 0;
}

int wos_udp_build_ipv4(wos_u32 source_ipv4, wos_u32 destination_ipv4,
                       wos_u16 source_port, wos_u16 destination_port,
                       const wos_u8 *payload, wos_u16 payload_length,
                       wos_u8 *out, wos_u32 capacity)
{
    wos_u16 length, checksum;
    if (!out || (payload_length && !payload))
        return -1;
    if ((wos_u32)payload_length + 8u > 65535u ||
        capacity < (wos_u32)payload_length + 8u)
        return -2;
    length = (wos_u16)(payload_length + 8u);
    write_be16(out, source_port);
    write_be16(out + 2, destination_port);
    write_be16(out + 4, length);
    out[6] = 0;
    out[7] = 0;
    for (wos_u16 i = 0; i < payload_length; ++i)
        out[8 + i] = payload[i];
    checksum = udp_checksum(source_ipv4, destination_ipv4, out, length);
    if (!checksum)
        checksum = 0xFFFFu;
    write_be16(out + 6, checksum);
    return (int)length;
}

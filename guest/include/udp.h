#ifndef WEBVIEWOS_UDP_H
#define WEBVIEWOS_UDP_H
typedef unsigned char wos_u8;
typedef unsigned short wos_u16;
typedef unsigned int wos_u32;

typedef struct {
    wos_u16 source_port;
    wos_u16 destination_port;
    const wos_u8 *payload;
    wos_u16 payload_length;
} wos_udp_datagram;

/* Parse an IPv4 UDP payload. IPv4 addresses are host-order numeric values
 * (for example 0xC0000201 for 192.0.2.1). A zero UDP checksum is accepted
 * as permitted by IPv4; nonzero checksums are verified. */
int wos_udp_parse_ipv4(const wos_u8 *packet, wos_u32 packet_length,
                       wos_u32 source_ipv4, wos_u32 destination_ipv4,
                       wos_udp_datagram *out);

/* Build a UDP header and payload. Returns total datagram length or < 0.
 * The output includes a mandatory checksum calculated for IPv4. */
int wos_udp_build_ipv4(wos_u32 source_ipv4, wos_u32 destination_ipv4,
                       wos_u16 source_port, wos_u16 destination_port,
                       const wos_u8 *payload, wos_u16 payload_length,
                       wos_u8 *out, wos_u32 capacity);
#endif

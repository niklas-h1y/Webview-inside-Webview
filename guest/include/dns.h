#ifndef WEBVIEWOS_DNS_H
#define WEBVIEWOS_DNS_H
typedef unsigned char u8;
typedef unsigned short u16;
typedef unsigned int u32;
/* Returns encoded query length, or a negative error. */
int wos_dns_build_a_query(const char *name,u16 id,u8 *out,u32 capacity);
/* Returns 0 and a host-order IPv4 integer on success, negative on failure. */
int wos_dns_parse_a_response(const u8 *msg,u32 length,u16 id,
                             const char *name,u32 *address);
#endif

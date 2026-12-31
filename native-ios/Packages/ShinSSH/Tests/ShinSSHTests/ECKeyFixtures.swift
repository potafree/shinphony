import Foundation

/// Deterministic EC keys made once with macOS `ssh-keygen -t ecdsa -m PEM`
/// (LibreSSL), which writes explicit curve parameters instead of a named-curve
/// OID and drops leading zero bytes of the private scalar. Test-only keys,
/// generated for FU-SSHHANG; `publicLine` is `ssh-keygen -y` of the same file.
enum ECKeyFixtures {
    /// P-256, explicit parameters, 32-byte scalar.
    static let p256Explicit = (privateKey: """
-----BEGIN EC PRIVATE KEY-----
MIIBaAIBAQQg13Gq73yeSJcVT3cqIuArFAFkdMs1W2FZ6U7qX9XO8tWggfowgfcC
AQEwLAYHKoZIzj0BAQIhAP////8AAAABAAAAAAAAAAAAAAAA////////////////
MFsEIP////8AAAABAAAAAAAAAAAAAAAA///////////////8BCBaxjXYqjqT57Pr
vVV2mIa8ZR0GsMxTsPY7zjw+J9JgSwMVAMSdNgiG5wSTamZ44ROdJreBn36QBEEE
axfR8uEsQkf4vOblY6RA8ncDfYEt6zOg9KE5RdiYwpZP40Li/hp/m47n60p8D54W
K84zV2sxXs7LtkBoN79R9QIhAP////8AAAAA//////////+85vqtpxeehPO5ysL8
YyVRAgEBoUQDQgAEPjjnpRfxaOOpdX/Ds4mQBLsUnH9REv860IZeiSJF08PThxmz
QCNqpqejZaeoRPdvv0EB2XQNOWfDRPngYn4jqQ==
-----END EC PRIVATE KEY-----
""",
        publicLine: "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBD4456UX8WjjqXV/w7OJkAS7FJx/URL/OtCGXokiRdPD04cZs0Ajaqano2WnqET3b79BAdl0DTlnw0T54GJ+I6k=")

    /// P-256, explicit parameters, 31-byte scalar (leading zero dropped).
    static let p256ShortScalar = (privateKey: """
-----BEGIN EC PRIVATE KEY-----
MIIBZwIBAQQfm+gdb49ngSbd1EjgN12YusauZxPwqrWgiyzrQdEdMKCB+jCB9wIB
ATAsBgcqhkjOPQEBAiEA/////wAAAAEAAAAAAAAAAAAAAAD///////////////8w
WwQg/////wAAAAEAAAAAAAAAAAAAAAD///////////////wEIFrGNdiqOpPns+u9
VXaYhrxlHQawzFOw9jvOPD4n0mBLAxUAxJ02CIbnBJNqZnjhE50mt4GffpAEQQRr
F9Hy4SxCR/i85uVjpEDydwN9gS3rM6D0oTlF2JjClk/jQuL+Gn+bjufrSnwPnhYr
zjNXazFezsu2QGg3v1H1AiEA/////wAAAAD//////////7zm+q2nF56E87nKwvxj
JVECAQGhRANCAARL1yp6Mx+65KoBLDCbZrPqul7qaka/bAsyMQPxLDni0Q1cU/G+
i0Mt/zolpl7mgCxt6BOHWFs8bMLuFRG+Fh2I
-----END EC PRIVATE KEY-----
""",
        publicLine: "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBEvXKnozH7rkqgEsMJtms+q6XupqRr9sCzIxA/EsOeLRDVxT8b6LQy3/OiWmXuaALG3oE4dYWzxswu4VEb4WHYg=")

    /// P-384, explicit parameters, 48-byte scalar.
    static let p384Explicit = (privateKey: """
-----BEGIN EC PRIVATE KEY-----
MIIB+gIBAQQwCChjXovAsC5QKdt50ozC255PcDnmpgQCzL9BYzccvFQ+T8xv8JeX
F5jPllBUWX3GoIIBWzCCAVcCAQEwPAYHKoZIzj0BAQIxAP//////////////////
///////////////////////+/////wAAAAAAAAAA/////zB7BDD/////////////
/////////////////////////////v////8AAAAAAAAAAP////wEMLMxL6fiPufk
mI4Fa+P4LRkYHZxu/oFBEgMUCI9QE4daxlY5jYou0Z0qhcjt0+wq7wMVAKM1kmqj
GaJ6HQCJamdzpIJ6zaxzBGEEqofKIr6LBTeOscce8yCtdG4dO2KLp5uYWfdB4IJU
KjhVAvJdv1UpbDpUXjhydgq3NhfeSpYmLG9dnpi/kpLcKfj0Hb0omhR86doxE7Xw
uMAKYLHOHX6BnXpDHXyQ6g5fAjEA////////////////////////////////x2NN
gfQ3Ld9YGg2ySLCneuzsGWrMxSlzAgEBoWQDYgAEUJmlRynRbrmVUshoIeaWsJ9K
dA1aPITHfCTUG2lTw5++QAqSaL02ap0OI+Eken6Vuvbh2uppX/F/O/eunssG4ygk
8cKKX8wuhMBU3bc9ew3XpNyqQyBXQGIyCqeYoea7
-----END EC PRIVATE KEY-----
""",
        publicLine: "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBFCZpUcp0W65lVLIaCHmlrCfSnQNWjyEx3wk1BtpU8OfvkAKkmi9NmqdDiPhJHp+lbr24drqaV/xfzv3rp7LBuMoJPHCil/MLoTAVN23PXsN16TcqkMgV0BiMgqnmKHmuw==")

    /// P-384, explicit parameters, 47-byte scalar.
    static let p384ShortScalar = (privateKey: """
-----BEGIN EC PRIVATE KEY-----
MIIB+QIBAQQvFLNC8lVUQZmy/poq2VpoB/eB4pKDjuF17f/Rzvy/x61mUZ6yjjvp
5VLn1+ZUb4SgggFbMIIBVwIBATA8BgcqhkjOPQEBAjEA////////////////////
//////////////////////7/////AAAAAAAAAAD/////MHsEMP//////////////
///////////////////////////+/////wAAAAAAAAAA/////AQwszEvp+I+5+SY
jgVr4/gtGRgdnG7+gUESAxQIj1ATh1rGVjmNii7RnSqFyO3T7CrvAxUAozWSaqMZ
onodAIlqZ3OkgnrNrHMEYQSqh8oivosFN46xxx7zIK10bh07Younm5hZ90HgglQq
OFUC8l2/VSlsOlReOHJ2Crc2F95KliYsb12emL+Sktwp+PQdvSiaFHzp2jETtfC4
wApgsc4dfoGdekMdfJDqDl8CMQD////////////////////////////////HY02B
9Dct31gaDbJIsKd67OwZaszFKXMCAQGhZANiAAT+G4l/MgChuy6hvRlmYWjI/aWL
eN9qdl4rHNNxJKBDJNatLmD6S5c71z0FoB07ZvFdHdVUhk0wCnYsKxdl+KnCrTzF
iIZry7TnW/+lOegClcMWIL99EJYzHL8+V493lCw=
-----END EC PRIVATE KEY-----
""",
        publicLine: "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBP4biX8yAKG7LqG9GWZhaMj9pYt432p2Xisc03EkoEMk1q0uYPpLlzvXPQWgHTtm8V0d1VSGTTAKdiwrF2X4qcKtPMWIhmvLtOdb/6U56AKVwxYgv30QljMcvz5Xj3eULA==")

    /// P-521, explicit parameters, 65-byte scalar.
    static let p521ShortScalar = (privateKey: """
-----BEGIN EC PRIVATE KEY-----
MIICnAIBAQRB9surWylnFUxmSh+Yo+Pmpci5YiECad4vd88IzhMfLkCyAvHXFog4
U0ouTXC7FAe5yfJdS66uePaSUDDJjgmZp+WgggHGMIIBwgIBATBNBgcqhkjOPQEB
AkIB////////////////////////////////////////////////////////////
//////////////////////////8wgZ4EQgH/////////////////////////////
/////////////////////////////////////////////////////////ARBUZU+
uWGOHJofkpohoLaFQO6i2nJbmbMV87i0iZGO8QnhVhk5Uex+k3sWUsC9O7G/BzVz
34g9LDTx70Uf1GtQPwADFQDQnogAKRy4U5bMZxc5MoSqoNpkugSBhQQAxoWOBrcE
BOnNnj7LZiOVtEKcZIE5BT+1Ifgor2BrTT26oUted+/nWSj+HcEnov+o3jNIs8GF
akKb+X5+McLlvWYBGDkpaniaO8AEXIpftCx9G9mY9URJV5tEaBevvRcnPmYsl+5y
mV70JkDFULkBP60HYTU8cIaicsJAiL6Udp/RZlACQgH/////////////////////
//////////////////////pRhoeDvy+Wa3/MAUj3CaXQO7XJuImcR667b7cekThk
CQIBAaGBiQOBhgAEAOjz+CJYB/hA1KfH84mKZoMFB4+5WEQhY1/a++gk0zYncIhr
825++QoVkBmSAg+PAGdheaF7vNZZarZhfucFUAGAAXwPDsqJpKfX+5ZNePfxkLho
iTTaE0f3TNosqIat2bdEfKOYvLUwBSQCuu+yCDe7fwLJcXP3E2LVzisbzFY0uid8
-----END EC PRIVATE KEY-----
""",
        publicLine: "ecdsa-sha2-nistp521 AAAAE2VjZHNhLXNoYTItbmlzdHA1MjEAAAAIbmlzdHA1MjEAAACFBADo8/giWAf4QNSnx/OJimaDBQePuVhEIWNf2vvoJNM2J3CIa/NufvkKFZAZkgIPjwBnYXmhe7zWWWq2YX7nBVABgAF8Dw7KiaSn1/uWTXj38ZC4aIk02hNH90zaLKiGrdm3RHyjmLy1MAUkArrvsgg3u38CyXFz9xNi1c4rG8xWNLonfA==")

    /// P-521, explicit parameters, 66-byte scalar.
    static let p521Explicit = (privateKey: """
-----BEGIN EC PRIVATE KEY-----
MIICnQIBAQRCAY+UsuKiKMOkis8L8H4IrB1Cw3xfqLSxmBVyMCpoB9q9hrKSVvmH
7LRfOnZzVHDs+CuuMyop13cy7hIzHeBfQAcuoIIBxjCCAcICAQEwTQYHKoZIzj0B
AQJCAf//////////////////////////////////////////////////////////
////////////////////////////MIGeBEIB////////////////////////////
//////////////////////////////////////////////////////////wEQVGV
PrlhjhyaH5KaIaC2hUDuotpyW5mzFfO4tImRjvEJ4VYZOVHsfpN7FlLAvTuxvwc1
c9+IPSw08e9FH9RrUD8AAxUA0J6IACkcuFOWzGcXOTKEqqDaZLoEgYUEAMaFjga3
BATpzZ4+y2YjlbRCnGSBOQU/tSH4KK9ga009uqFLXnfv51ko/h3BJ6L/qN4zSLPB
hWpCm/l+fjHC5b1mARg5KWp4mjvABFyKX7QsfRvZmPVESVebRGgXr70XJz5mLJfu
cple9CZAxVC5AT+tB2E1PHCGonLCQIi+lHaf0WZQAkIB////////////////////
///////////////////////6UYaHg78vlmt/zAFI9wml0Du1ybiJnEeuu2+3HpE4
ZAkCAQGhgYkDgYYABAH3QQL1GARQKfbRcLkdwR17ohyKAA9+H0k1wWRqYmOhg2o0
trtpmw/GthdStPCegmBqrZBvUjiZ3zre6YcIbVgfswEZhqydSFCYnO5u2uah4GpE
/pHnoN+y4MUo3nw+XXej7pdqK6K43VPzLw9Pxy5hlUApwPG1zHI5urn+3tLyTuDF
dg==
-----END EC PRIVATE KEY-----
""",
        publicLine: "ecdsa-sha2-nistp521 AAAAE2VjZHNhLXNoYTItbmlzdHA1MjEAAAAIbmlzdHA1MjEAAACFBAH3QQL1GARQKfbRcLkdwR17ohyKAA9+H0k1wWRqYmOhg2o0trtpmw/GthdStPCegmBqrZBvUjiZ3zre6YcIbVgfswEZhqydSFCYnO5u2uah4GpE/pHnoN+y4MUo3nw+XXej7pdqK6K43VPzLw9Pxy5hlUApwPG1zHI5urn+3tLyTuDFdg==")

    /// The 65-byte P-521 key above rewritten by `ssh-keygen -p -m PKCS8`: named-curve OID, 65-byte scalar.
    static let p521ShortScalarPKCS8 = (privateKey: """
-----BEGIN PRIVATE KEY-----
MIHtAgEAMBAGByqGSM49AgEGBSuBBAAjBIHVMIHSAgEBBEH2y6tbKWcVTGZKH5ij
4+alyLliIQJp3i93zwjOEx8uQLIC8dcWiDhTSi5NcLsUB7nJ8l1Lrq549pJQMMmO
CZmn5aGBiQOBhgAEAOjz+CJYB/hA1KfH84mKZoMFB4+5WEQhY1/a++gk0zYncIhr
825++QoVkBmSAg+PAGdheaF7vNZZarZhfucFUAGAAXwPDsqJpKfX+5ZNePfxkLho
iTTaE0f3TNosqIat2bdEfKOYvLUwBSQCuu+yCDe7fwLJcXP3E2LVzisbzFY0uid8
-----END PRIVATE KEY-----
""",
        publicLine: "ecdsa-sha2-nistp521 AAAAE2VjZHNhLXNoYTItbmlzdHA1MjEAAAAIbmlzdHA1MjEAAACFBADo8/giWAf4QNSnx/OJimaDBQePuVhEIWNf2vvoJNM2J3CIa/NufvkKFZAZkgIPjwBnYXmhe7zWWWq2YX7nBVABgAF8Dw7KiaSn1/uWTXj38ZC4aIk02hNH90zaLKiGrdm3RHyjmLy1MAUkArrvsgg3u38CyXFz9xNi1c4rG8xWNLonfA==")
}

"""
CMAS-HackRF: Emergency Alert Broadcast Tool

A standalone tool for transmitting CMAS/PWS emergency alerts using HackRF One.

WARNING: For authorized security research only. Operate only in a Faraday cage.
"""

__version__ = "1.0.0"
__author__ = "CMAS-PWS Research Project"

from .sib12_encoder import SIB12Encoder, CMASAlertType, encode_gsm7bit_simple
from .lte_generator import LTEConfig, LTEDownlinkGenerator
from .hackrf_tx import HackRFConfig, HackRFTransmitter, HackRFRecorder

__all__ = [
    'SIB12Encoder',
    'CMASAlertType',
    'encode_gsm7bit_simple',
    'LTEConfig',
    'LTEDownlinkGenerator',
    'HackRFConfig',
    'HackRFTransmitter',
    'HackRFRecorder',
]

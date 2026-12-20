"""OpenTelemetry tracing for frigate-genai.

Traces go over OTLP/HTTP to OTEL_EXPORTER_OTLP_ENDPOINT when that variable is
set; without it this module is inert and no OpenTelemetry objects are created.
"""

import os

ENABLED = bool(os.environ.get("OTEL_EXPORTER_OTLP_ENDPOINT"))

_provider = None


def init(default_name: str) -> None:
    """Install the global tracer provider, exporting spans over OTLP/HTTP."""
    global _provider
    if not ENABLED or _provider is not None:
        return
    from opentelemetry.exporter.otlp.proto.http.trace_exporter import OTLPSpanExporter
    from opentelemetry.sdk.resources import Resource
    from opentelemetry.sdk.trace import TracerProvider
    from opentelemetry.sdk.trace.export import BatchSpanProcessor
    from opentelemetry.trace import set_tracer_provider

    service_name = os.environ.get("OTEL_SERVICE_NAME") or default_name
    provider = TracerProvider(resource=Resource.create({"service.name": service_name}))
    provider.add_span_processor(BatchSpanProcessor(OTLPSpanExporter()))
    set_tracer_provider(provider)
    _provider = provider


def interceptors() -> list:
    """Temporal client interceptors; workers built from that client inherit them."""
    if not ENABLED:
        return []
    from temporalio.contrib.opentelemetry import TracingInterceptor
    return [TracingInterceptor()]

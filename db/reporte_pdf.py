"""
PDF de auditoria y seguimiento que acompana a los correos de estado del ETL (alertas del monitor, resumen
diario y reporte Solar). Todos comparten el formato: carta horizontal, encabezado con numero de documento,
fecha de generacion, servidor/base, periodo y alcance; estado general destacado; tablas; y en cada pagina
el titulo, el numero de documento y "Pagina X de Y".

Requiere reportlab (python -s -m pip install reportlab). Si no esta instalado, o el PDF falla, el correo
sale igual sin adjunto: usar adjunto_seguro().
"""
import datetime
from xml.sax.saxutils import escape

try:
    from reportlab.lib import colors
    from reportlab.lib.enums import TA_CENTER
    from reportlab.lib.pagesizes import landscape, letter
    from reportlab.lib.styles import ParagraphStyle
    from reportlab.lib.units import mm
    from reportlab.pdfgen import canvas as rl_canvas
    from reportlab.platypus import KeepTogether, Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle
    ERROR_REPORTLAB = None
except ImportError as exc:  # el correo sale sin PDF
    ERROR_REPORTLAB = exc

# Colores por nivel (texto, fondo). Los mismos que los correos HTML.
NIVELES = {
    "ok": ("#1b7f3b", "#e3f3e8"),
    "advertencia": ("#b26a00", "#fdf0d9"),
    "error": ("#b00020", "#f8d7da"),
    "info": ("#1f4e79", "#e1ecf7"),
    "neutro": ("#555555", "#eeeeee"),
    "falta": ("#b00020", "#ffffff"),  # programado y no corrio (con borde rojo en la grilla)
}
NIVEL_ESTADO = {"OK": "ok", "EXITO": "ok", "RECUPERADO": "advertencia", "ADVERTENCIA": "advertencia",
                "EN PROCESO": "advertencia", "ERROR": "error", "FALLO": "error", "CRITICA": "error",
                "NO CORRIO": "error", "OMITIDO": "neutro",
                "PROGRAMADO": "info", "SERVIDOR": "advertencia", "CRITICO": "error", "SIN DETERMINAR": "advertencia"}
GRIS_BORDE = "#c8c8c8"
GRIS_ENCABEZADO = "#e9edf2"
FILAS_SIN_CORTE = 20


def codigo_documento(prefijo: str, ahora: datetime.datetime) -> str:
    """Numero del documento, ej. ETL-RES-20261014-0830."""
    return f"ETL-{prefijo}-{ahora:%Y%m%d-%H%M}"


def _estilos() -> dict:
    base = dict(fontName="Helvetica", fontSize=8, leading=10)
    return {
        "titulo": ParagraphStyle("titulo", fontName="Helvetica-Bold", fontSize=15, leading=18, spaceAfter=2),
        "subtitulo": ParagraphStyle("subtitulo", fontName="Helvetica", fontSize=9, leading=11,
                                    textColor=colors.HexColor("#555555")),
        "seccion": ParagraphStyle("seccion", fontName="Helvetica-Bold", fontSize=11, leading=14, spaceBefore=10,
                                  spaceAfter=4, textColor=colors.HexColor("#1f4e79")),
        "texto": ParagraphStyle("texto", **base),
        "nota": ParagraphStyle("nota", fontName="Helvetica", fontSize=7, leading=9,
                               textColor=colors.HexColor("#666666"), spaceAfter=4),
        "celda": ParagraphStyle("celda", fontName="Helvetica", fontSize=7, leading=8.5),
        "celda_der": ParagraphStyle("celda_der", fontName="Helvetica", fontSize=7, leading=8.5, alignment=2),
        "celda_th": ParagraphStyle("celda_th", fontName="Helvetica-Bold", fontSize=7, leading=8.5),
        "mono": ParagraphStyle("mono", fontName="Courier", fontSize=6.5, leading=8),
        "estado": ParagraphStyle("estado", fontName="Helvetica-Bold", fontSize=11, leading=14),
        "mini": ParagraphStyle("mini", fontName="Helvetica", fontSize=5.5, leading=6.5, alignment=TA_CENTER),
        "mini_b": ParagraphStyle("mini_b", fontName="Helvetica-Bold", fontSize=6, leading=7, alignment=TA_CENTER),
    }


def _texto(valor) -> str:
    """Texto de una celda, escapado para los Paragraph de reportlab (saltos de linea como <br/>)."""
    return escape("" if valor is None else str(valor)).replace("\n", "<br/>")


class Mono(str):
    """Celda en letra de ancho fijo (salidas de consola)."""


class DocumentoPdf:
    """Documento de auditoria. Uso: doc = DocumentoPdf(...); doc.estado(...); doc.seccion(...); doc.tabla(...);
    datos = doc.bytes()."""

    def __init__(self, titulo: str, codigo: str, env: dict, generado: datetime.datetime, generador: str,
                 periodo: str = None, alcance: str = None, otros: list = None):
        if ERROR_REPORTLAB is not None:
            raise RuntimeError(f"reportlab no esta instalado ({ERROR_REPORTLAB}); "
                               "instalarlo con: python -s -m pip install reportlab")
        self.titulo, self.codigo, self.generado, self.generador = titulo, codigo, generado, generador
        self.e = _estilos()
        self.ancho = landscape(letter)[0] - 20 * mm
        self.partes = [Paragraph(escape(f"ETL JAREMAR - {titulo}"), self.e["titulo"]),
                       Paragraph("Documento de auditoria y seguimiento del data warehouse", self.e["subtitulo"]),
                       Spacer(1, 4)]
        meta = [("Documento", codigo), ("Generado", f"{generado:%d/%m/%Y %H:%M:%S}"),
                ("Servidor / base", f"{env.get('JAREMAR_SERVER', '?')} / {env.get('JAREMAR_DATABASE', '?')}")]
        if periodo:
            meta.append(("Periodo", periodo))
        if alcance:
            meta.append(("Alcance", alcance))
        meta += list(otros or [])
        meta.append(("Generado por", generador))
        filas = [[Paragraph(f"<b>{escape(k)}</b>", self.e["celda"]), Paragraph(_texto(v), self.e["celda"])]
                 for k, v in meta]
        t = Table(filas, colWidths=[32 * mm, self.ancho - 32 * mm], hAlign="LEFT")
        t.setStyle(TableStyle([("BOX", (0, 0), (-1, -1), 0.5, colors.HexColor(GRIS_BORDE)),
                               ("INNERGRID", (0, 0), (-1, -1), 0.25, colors.HexColor(GRIS_BORDE)),
                               ("BACKGROUND", (0, 0), (0, -1), colors.HexColor(GRIS_ENCABEZADO)),
                               ("VALIGN", (0, 0), (-1, -1), "MIDDLE"),
                               ("TOPPADDING", (0, 0), (-1, -1), 2), ("BOTTOMPADDING", (0, 0), (-1, -1), 2)]))
        self.partes += [t, Spacer(1, 6)]

    # --- Contenido ---------------------------------------------------------------

    def estado(self, texto: str, nivel: str, detalle: str = None) -> None:
        """Recuadro con el estado general (nivel: ok, advertencia, error, info)."""
        fg, bg = NIVELES[nivel]
        contenido = f"<font color='{fg}'>{escape(texto)}</font>"
        if detalle:
            contenido += f"<br/><font size='8' color='#333333'>{_texto(detalle)}</font>"
        t = Table([[Paragraph(contenido, self.e["estado"])]], colWidths=[self.ancho], hAlign="LEFT")
        t.setStyle(TableStyle([("BACKGROUND", (0, 0), (-1, -1), colors.HexColor(bg)),
                               ("LINEBEFORE", (0, 0), (0, -1), 4, colors.HexColor(fg)),
                               ("LEFTPADDING", (0, 0), (-1, -1), 8), ("TOPPADDING", (0, 0), (-1, -1), 5),
                               ("BOTTOMPADDING", (0, 0), (-1, -1), 6)]))
        self.partes += [t, Spacer(1, 4)]

    def seccion(self, titulo: str) -> None:
        self.partes.append(Paragraph(escape(titulo), self.e["seccion"]))

    def texto(self, texto: str) -> None:
        self.partes.append(Paragraph(_texto(texto), self.e["texto"]))

    def nota(self, texto: str) -> None:
        self.partes.append(Paragraph(_texto(texto), self.e["nota"]))

    def tabla(self, encabezados: list, filas: list, numericas: set = frozenset(), anchos: list = None,
              columna_estado: int = None, vacia: str = None) -> None:
        """Tabla con encabezado repetido en cada pagina. anchos en mm (None reparte el resto); columna_estado:
        indice de la columna cuyo valor (OK, ERROR, ...) colorea la celda."""
        if not filas:
            if vacia:
                self.texto(vacia)
            return
        datos = [[Paragraph(escape(h), self.e["celda_th"]) for h in encabezados]]
        estilo = [("BOX", (0, 0), (-1, -1), 0.5, colors.HexColor(GRIS_BORDE)),
                  ("INNERGRID", (0, 0), (-1, -1), 0.25, colors.HexColor(GRIS_BORDE)),
                  ("BACKGROUND", (0, 0), (-1, 0), colors.HexColor(GRIS_ENCABEZADO)),
                  ("VALIGN", (0, 0), (-1, -1), "TOP"),
                  ("TOPPADDING", (0, 0), (-1, -1), 2), ("BOTTOMPADDING", (0, 0), (-1, -1), 2),
                  ("LEFTPADDING", (0, 0), (-1, -1), 3), ("RIGHTPADDING", (0, 0), (-1, -1), 3)]
        fondos_estado = []  # despues de las filas alternas, para que no los tapen
        for i, fila in enumerate(filas, start=1):
            celdas = []
            for j, valor in enumerate(fila):
                if isinstance(valor, Mono):
                    celdas.append(Paragraph(_texto(valor), self.e["mono"]))
                    continue
                txt = _texto(valor)
                if j == columna_estado and str(valor) in NIVEL_ESTADO:
                    fg, bg = NIVELES[NIVEL_ESTADO[str(valor)]]
                    txt = f"<b><font color='{fg}'>{txt}</font></b>"
                    fondos_estado.append(("BACKGROUND", (j, i), (j, i), colors.HexColor(bg)))
                celdas.append(Paragraph(txt, self.e["celda_der" if j in numericas else "celda"]))
            datos.append(celdas)
            if i % 2 == 0:
                estilo.append(("BACKGROUND", (0, i), (-1, i), colors.HexColor("#f7f9fb")))
        t = Table(datos, colWidths=self._anchos(anchos, len(encabezados)), repeatRows=1, hAlign="LEFT")
        t.setStyle(TableStyle(estilo + fondos_estado))
        # una tabla corta no se parte entre paginas, y va con el titulo de su seccion
        if len(filas) <= FILAS_SIN_CORTE:
            bloque = [t]
            if self.partes and getattr(self.partes[-1], "style", None) is self.e["seccion"]:
                bloque.insert(0, self.partes.pop())
            self.partes += [KeepTogether(bloque), Spacer(1, 4)]
        else:
            self.partes += [t, Spacer(1, 4)]

    def _anchos(self, anchos: list, n: int) -> list:
        if not anchos:
            return [self.ancho / n] * n
        fijos = sum(a for a in anchos if a)
        libres = sum(1 for a in anchos if not a)
        resto = (self.ancho - fijos * mm) / libres if libres else 0
        return [a * mm if a else resto for a in anchos]

    def grilla_horaria(self, filas: list, leyenda: list) -> None:
        """Tabla de 48 lapsos de 30 min (00:00 a 23:30). filas: [(etiqueta, [celda x 48])], cada celda None
        o (texto, nivel). leyenda: [(texto, nivel, descripcion)]."""
        ancho_etiqueta = 30 * mm
        ancho_lapso = (self.ancho - ancho_etiqueta) / 48
        enc_hora = [Paragraph("<b>Dominio</b>", self.e["celda_th"])]
        enc_min = [""]
        for h in range(24):
            enc_hora += [Paragraph(f"{h:02d}", self.e["mini_b"]), ""]
            enc_min += [Paragraph("00", self.e["mini"]), Paragraph("30", self.e["mini"])]
        datos = [enc_hora, enc_min]
        estilo = [("BOX", (0, 0), (-1, -1), 0.5, colors.HexColor("#999999")),
                  ("INNERGRID", (0, 0), (-1, -1), 0.2, colors.HexColor(GRIS_BORDE)),
                  ("BACKGROUND", (0, 0), (-1, 1), colors.HexColor(GRIS_ENCABEZADO)),
                  ("SPAN", (0, 0), (0, 1)),
                  ("VALIGN", (0, 0), (-1, -1), "MIDDLE"),
                  ("LEFTPADDING", (1, 0), (-1, -1), 0), ("RIGHTPADDING", (1, 0), (-1, -1), 0),
                  ("TOPPADDING", (0, 0), (-1, -1), 1.5), ("BOTTOMPADDING", (0, 0), (-1, -1), 1.5)]
        for h in range(24):
            c = 1 + 2 * h
            estilo.append(("SPAN", (c, 0), (c + 1, 0)))
            # linea mas marcada en cada hora
            estilo.append(("LINEBEFORE", (c, 0), (c, -1), 0.6, colors.HexColor("#999999")))
        for i, (etiqueta, celdas) in enumerate(filas, start=2):
            fila = [Paragraph(f"<b>{escape(etiqueta)}</b>", self.e["celda"])]
            for j, celda in enumerate(celdas, start=1):
                if not celda:
                    fila.append("")
                    continue
                texto, nivel = celda
                fg, bg = NIVELES[nivel]
                fila.append(Paragraph(f"<font color='{fg}'>{escape(texto)}</font>", self.e["mini_b"]))
                estilo.append(("BACKGROUND", (j, i), (j, i), colors.HexColor(bg)))
                if nivel == "falta":
                    estilo.append(("BOX", (j, i), (j, i), 1, colors.HexColor(fg)))
            datos.append(fila)
        t = Table(datos, colWidths=[ancho_etiqueta] + [ancho_lapso] * 48, repeatRows=2, hAlign="LEFT")
        t.setStyle(TableStyle(estilo))
        celdas_ley = []
        for texto, nivel, descripcion in leyenda:
            fg, bg = NIVELES[nivel]
            celdas_ley.append(Paragraph(f"<font color='{fg}' backColor='{bg}'><b>&nbsp;{escape(texto)}&nbsp;</b></font>"
                                        f" {escape(descripcion)}", self.e["nota"]))
        por_fila = 4
        ley = [celdas_ley[k:k + por_fila] + [""] * (por_fila - len(celdas_ley[k:k + por_fila]))
               for k in range(0, len(celdas_ley), por_fila)]
        tl = Table(ley, colWidths=[self.ancho / por_fila] * por_fila, hAlign="LEFT")
        tl.setStyle(TableStyle([("LEFTPADDING", (0, 0), (-1, -1), 0), ("TOPPADDING", (0, 0), (-1, -1), 1),
                                ("BOTTOMPADDING", (0, 0), (-1, -1), 0)]))
        self.partes += [KeepTogether([t, Spacer(1, 3), tl]), Spacer(1, 4)]

    # --- Salida ------------------------------------------------------------------

    def bytes(self) -> bytes:
        import io
        salida = io.BytesIO()
        titulo, codigo, generador, generado = self.titulo, self.codigo, self.generador, self.generado

        class CanvasNumerado(rl_canvas.Canvas):
            """Dibuja encabezado y pie en cada pagina, con "Pagina X de Y" (dos pasadas)."""

            def __init__(self, *args, **kwargs):
                super().__init__(*args, **kwargs)
                self._paginas = []

            def showPage(self):
                self._paginas.append(dict(self.__dict__))
                self._startPage()

            def save(self):
                total = len(self._paginas)
                for pagina in self._paginas:
                    self.__dict__.update(pagina)
                    self._marco(total)
                    super().showPage()
                super().save()

            def _marco(self, total: int):
                ancho, alto = landscape(letter)
                self.setFont("Helvetica", 7)
                self.setFillColor(colors.HexColor("#666666"))
                self.drawString(10 * mm, alto - 7 * mm, f"ETL JAREMAR - {titulo}")
                self.drawRightString(ancho - 10 * mm, alto - 7 * mm, codigo)
                self.setStrokeColor(colors.HexColor(GRIS_BORDE))
                self.line(10 * mm, alto - 8.5 * mm, ancho - 10 * mm, alto - 8.5 * mm)
                self.line(10 * mm, 9 * mm, ancho - 10 * mm, 9 * mm)
                self.drawString(10 * mm, 5.5 * mm, f"Generado por {generador} el {generado:%d/%m/%Y %H:%M}")
                self.drawRightString(ancho - 10 * mm, 5.5 * mm, f"Pagina {self._pageNumber} de {total}")

        doc = SimpleDocTemplate(salida, pagesize=landscape(letter), leftMargin=10 * mm, rightMargin=10 * mm,
                                topMargin=12 * mm, bottomMargin=13 * mm, title=f"ETL JAREMAR - {titulo}",
                                author="JaremarDW", subject=codigo, creator=generador)
        doc.build(self.partes, canvasmaker=CanvasNumerado)
        return salida.getvalue()


def adjunto_seguro(armar, nombre: str, log=print):
    """Ejecuta armar() -> bytes del PDF. Devuelve ([(nombre, bytes)], None) o ([], motivo) si fallo, para que
    el correo salga igual sin el adjunto."""
    try:
        return [(nombre, armar())], None
    except Exception as exc:
        motivo = f"No se pudo generar el PDF {nombre}: {exc}"
        log(motivo)
        return [], motivo

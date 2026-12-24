"""Retrouve: reencontra as suas fotos. Uso: retrouve index [--amostra N] | retrouve serve"""
import argparse


def main() -> None:
    ap = argparse.ArgumentParser(prog="retrouve", description="Reencontra as suas fotos.")
    sub = ap.add_subparsers(dest="cmd", required=True)
    i = sub.add_parser("index", help="indexa a biblioteca (retoma de onde parou)")
    i.add_argument("--amostra", type=int, help="indexa só N fotos sorteadas (teste)")
    i.add_argument("--limite", type=int, help="indexa no máximo N fotos nesta rodada")
    sub.add_parser("mcp", help="servidor MCP (para o Claude)")
    sub.add_parser("exportar", help="gera o site estático (para abrir de qualquer lugar)")
    sv = sub.add_parser("serve", help="abre a interface de busca")
    sv.add_argument("--fechar-apos", type=int, metavar="MIN", help="fecha sozinho após MIN minutos sem uso")
    a = ap.parse_args()
    if a.cmd == "index":
        from .indexer import index
        index(sample=a.amostra, limit=a.limite)
    elif a.cmd == "exportar":
        from .exportar import exportar
        exportar()
    elif a.cmd == "mcp":
        from .mcp_server import run
        run()
    else:
        from .server import serve
        serve(a.fechar_apos)

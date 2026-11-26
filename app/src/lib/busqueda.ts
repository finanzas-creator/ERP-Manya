import { useEffect, useState } from 'react'

/** Mínimo de letras para buscar en toda la historia (con menos, la búsqueda filtra solo lo que se ve). */
export const MIN_BUSQUEDA = 2

/** El texto escrito, una vez que la persona dejó de teclear: evita una consulta por cada letra. */
export function useBusqueda(texto: string, espera = 300) {
  const [valor, setValor] = useState(texto.trim())
  useEffect(() => {
    const t = setTimeout(() => setValor(texto.trim()), espera)
    return () => clearTimeout(t)
  }, [texto, espera])
  return valor.length >= MIN_BUSQUEDA ? valor : ''
}

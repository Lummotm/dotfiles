def is_irred(p=None, ring=QQ):
    if p is None:
        print("Uso: is_irred(p, ring=QQ)")
        print("Comprueba si el polinomio 'p' es irreducible sobre 'ring' (por defecto QQ).")
        print("Ejemplos:")
        print("  is_irred(x^2 + 1)          -> True")
        print("  is_irred(x^2 + 1, GF(2))   -> False")
        print("  is_irred(x^2 + 1, CC)      -> False")
        return
    # Si p es una expresión simbólica (ej: x^2 + 1 sin definir anillo), la convierte
    if hasattr(p, 'polynomial'):
        p = p.polynomial(ring)
    return p.is_irreducible()


def is_irred(p=None, ring=QQ):
    if p is None:
        print("Uso: is_irred(polinomio, [anillo=QQ])")
        print("Ejemplos:")
        print("  is_irred(x^2 + 1)          -> True en Q")
        print("  is_irred(x^2 + 1, GF(2))   -> False en F_2")
        return
    if hasattr(p, 'polynomial'):
        p = p.polynomial(ring)
    return p.is_irreducible()

def pol_mod(eq=None, m=None):
    if eq is None or m is None:
        print("Uso: pol_mod(ecuacion_o_polinomio, modulo)")
        print("Ejemplos:")
        print("  pol_mod(x^3 + x == 5, 14)  -> resuelve x^3 + x ≡ 5 (mod 14)")
        print("  pol_mod(x^2 + 1, 5)        -> asume == 0 (mod 5)")
        return
    if not hasattr(eq, 'lhs'):
        eq = eq == 0
    sols = solve_mod(eq, m)
    return [s[0] for s in sols] if sols and len(sols[0]) == 1 else sols

def sist_mod(ecuaciones=None, variables=None, m=None):
    if ecuaciones is None or variables is None or m is None:
        print("Uso: sist_mod([lista_ecuaciones], [variables], modulo)")
        print("Ejemplo:")
        print("  var('x y'); sist_mod([2*x + y == 3, x - y == 1], [x, y], 7)")
        return
    R = Integers(m)
    A, b = linear_eqns_to_matrix(ecuaciones, variables)
    A = A.change_ring(R)
    b = b.change_ring(R)
    try:
        return A.solve_right(b)
    except ValueError:
        return "Sin solución en módulo " + str(m)

def tcr(restos=None, modulos=None):
    if restos is None or modulos is None:
        print("Uso: tcr([lista_restos], [lista_modulos])")
        print("Ejemplo:")
        print("  tcr([2, 3, 2], [3, 5, 7])  -> x ≡ 23 (mod 105)")
        return
    try:
        sol = crt(restos, modulos)
        M = lcm(modulos)
        return f"x ≡ {sol} (mod {M})"
    except ValueError:
        return "Sistema incompatible (sin solución)"

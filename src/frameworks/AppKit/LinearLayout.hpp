// SPDX-License-Identifier: MIT
#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <functional>
#include <map>
#include <utility>
#include <vector>

namespace mine::layout {
using Row = std::vector<double>;
struct Term {
    size_t variable;
    double coefficient;
    Term(size_t v, double k) : variable(v), coefficient(k) {}
    bool operator==(const Term &) const = default;
};
using Terms = std::vector<Term>;
using Priorities = std::map<double, std::vector<size_t>, std::greater<double>>;
using PriorityComponentCounts = std::map<double, size_t, std::greater<double>>;

// Fixed-width views for the ARM guest. The solver receives only numbers.
// Collection layouts and Objective-C objects stay on their originating side.
struct BoundView { uint64_t terms, count; double limit; };
struct PriorityView { uint64_t errors, count; double priority; };
struct EquationView {
    uint64_t first, count, error;
    int64_t relation;
    double constant, priority;
    bool operator==(const EquationView &) const = default;
};
static_assert(sizeof(Term) == 16 && sizeof(BoundView) == 24 && sizeof(PriorityView) == 24);
static_assert(sizeof(EquationView) == 48);
#if defined(__APPLE__) && defined(__aarch64__)
extern "C" int mine_host_arm64_layout_solve(size_t variables, const BoundView *, size_t,
                                            const PriorityView *, size_t, double *);
extern "C" int mine_host_arm64_layout_equations(size_t variables, const EquationView *, size_t,
                                                const Term *, size_t, double *);
#endif
constexpr double epsilon = 1e-8;
struct Bound {
    Terms terms;
    double limit;
    bool operator==(const Bound &other) const {
        return limit == other.limit && terms == other.terms;
    }
};

/* Rows express A*x <= b with x >= 0. Negative right sides need a temporary
 * basic variable. First minimize those artificials, then optimize the caller's
 * objective using the same feasible basis. Bland's rule breaks pivot ties. */
class Tableau {
    size_t columns;
    std::vector<Row> rows;
    std::vector<size_t> basic;
    std::vector<bool> isBasic;
    std::vector<size_t> pivotColumns;
    std::vector<size_t> pivotRows;
    std::vector<bool> artificial;
    bool feasible = false;
    void collectPivotRows(size_t column) {
        pivotRows.clear();
        for (size_t i = 0; i < rows.size(); ++i)
            if (std::abs(rows[i][column]) >= epsilon)
                pivotRows.push_back(i);
    }
    void pivot(size_t row, size_t column) {
        Row &p = rows[row];
        double divisor = p[column];
        // Layout rows remain sparse even though the tableau has dense storage.
        // Reuse this exact nonzero set for every row and the objective update.
        // Small nonzero coefficients must retain the original arithmetic.
        pivotColumns.clear();
        for (size_t j = 0; j < p.size(); j++) {
            if (p[j] != 0) {
                p[j] /= divisor;
                if (p[j] == 0) continue;
                pivotColumns.push_back(j);
            }
        }
        p[column] = 1;
        for (size_t i : pivotRows)
            if (i != row) {
                double factor = rows[i][column];
                for (size_t j : pivotColumns)
                    rows[i][j] -= factor * p[j];
                rows[i][column] = 0;
            }
        isBasic[basic[row]] = false;
        basic[row] = column;
        isBasic[column] = true;
    }
    bool optimize(const Row &cost) {
        Row reduced = cost;
        for (size_t i = 0; i < rows.size(); i++) {
            double w = cost[basic[i]];
            if (!w)
                continue;
            for (size_t j = 0; j < columns; ++j)
                reduced[j] -= w * rows[i][j];
        }
        size_t firstCandidate = 0;
        for (;;) {
            size_t enter = columns;
            for (size_t j = firstCandidate; j < columns; j++)
                if (reduced[j] > epsilon) {
                    enter = j;
                    break;
                }
            if (enter == columns)
                return true;
            size_t leave = rows.size();
            double best = 0;
            // Reuse the ratio test's candidate column for elimination.
            // Most rows in a layout problem do not intersect this pivot.
            pivotRows.clear();
            for (size_t i = 0; i < rows.size(); ++i) {
                const double coefficient = rows[i][enter];
                if (std::abs(coefficient) >= epsilon)
                    pivotRows.push_back(i);
                if (coefficient > epsilon) {
                    double ratio = std::max(0.0, rows[i].back()) / coefficient;
                    if (leave == rows.size() || ratio < best - epsilon ||
                        (std::abs(ratio - best) <= epsilon && basic[i] < basic[leave])) {
                        leave = i;
                        best = ratio;
                    }
                }
            }
            if (leave == rows.size())
                return false;
            pivot(leave, enter);
            double weight = reduced[enter];
            // Bland's rule still chooses the first positive coefficient.
            // A smaller index can only become eligible if this pivot touched it.
            firstCandidate = std::min(enter + 1, pivotColumns.front());
            for (size_t j : pivotColumns)
                if (j < columns)
                    reduced[j] -= weight * rows[leave][j];
            reduced[enter] = 0;
        }
    }

  public:
    Tableau(size_t vars, const std::vector<Bound> &bounds) {
        size_t extras = bounds.size();
        for (auto &b : bounds)
            if (b.limit < 0)
                extras++;
        columns = vars + extras;
        artificial.resize(columns);
        isBasic.resize(columns);
        basic.reserve(bounds.size());
        rows.reserve(bounds.size());
        pivotColumns.reserve(columns + 1);
        pivotRows.reserve(bounds.size());
        size_t next = vars;
        for (auto &b : bounds) {
            Row row(columns + 1);
            double sign = b.limit < 0 ? -1 : 1;
            for (auto [v, k] : b.terms)
                row[v] += sign * k;
            row.back() = sign * b.limit;
            row[next] = sign;
            size_t entry = next++;
            if (sign < 0) {
                entry = next++;
                row[entry] = 1;
                artificial[entry] = true;
            }
            basic.push_back(entry);
            isBasic[entry] = true;
            rows.push_back(std::move(row));
        }
    }
    bool prepare() {
        const bool hasArtificials =
            std::any_of(artificial.begin(), artificial.end(), [](bool value) { return value; });
        if (hasArtificials) {
            Row cost(columns);
            for (size_t j = 0; j < columns; j++)
                if (artificial[j])
                    cost[j] = -1;
            if (!optimize(cost))
                return false;
        }
        for (size_t i = rows.size(); i--;) {
            if (!artificial[basic[i]])
                continue;
            if (rows[i].back() > 1e-6)
                return false;
            size_t enter = columns;
            for (size_t j = 0; j < columns; j++)
                if (!artificial[j] && !isBasic[j] && std::abs(rows[i][j]) > epsilon) {
                    enter = j;
                    break;
                }
            if (enter != columns) {
                collectPivotRows(enter);
                pivot(i, enter);
            } else {
                isBasic[basic[i]] = false;
                rows.erase(rows.begin() + i);
                basic.erase(basic.begin() + i);
            }
        }
        // Phase-I artificial variables are fixed to zero once feasibility is
        // established. Compact them out before all priority optimizations.
        // Keep the order of every surviving column for the same pivot ties.
        if (hasArtificials) {
            std::vector<size_t> kept;
            kept.reserve(columns);
            for (size_t j = 0; j < columns; ++j)
                if (!artificial[j]) kept.push_back(j);
            std::vector<size_t> mapping(columns);
            for (size_t j = 0; j < kept.size(); ++j) mapping[kept[j]] = j;
            for (Row &row : rows) {
                for (size_t j = 0; j < kept.size(); ++j) row[j] = row[kept[j]];
                row[kept.size()] = row.back();
                row.resize(kept.size() + 1);
            }
            columns = kept.size();
            isBasic.assign(columns, false);
            for (size_t &entry : basic) { entry = mapping[entry]; isBasic[entry] = true; }
            artificial.assign(columns, false);
            pivotColumns.clear();
        }
        feasible = true;
        return true;
    }
    // A priority optimum becomes a bound for the next priority. Substitute the
    // current basis into that row, keeping its feasible solution instead of
    // rebuilding and finding the same basis for every priority tier.
    bool restrict(const Bound &bound) {
        size_t slack = columns++;
        artificial.push_back(false);
        isBasic.push_back(true);
        for (Row &row : rows)
            row.insert(row.end() - 1, 0);
        Row row(columns + 1);
        for (auto [v, k] : bound.terms)
            row[v] += k;
        row[slack] = 1;
        row.back() = bound.limit;
        for (size_t i = 0; i < rows.size(); i++) {
            double factor = row[basic[i]];
            if (!factor)
                continue;
            for (size_t j = 0; j < columns; ++j)
                row[j] -= factor * rows[i][j];
            row.back() -= factor * rows[i].back();
            row[basic[i]] = 0;
        }
        if (row.back() < -1e-6)
            return false;
        row.back() = std::max(0., row.back());
        rows.push_back(std::move(row));
        basic.push_back(slack);
        return true;
    }
    bool solve(const Row &objective, Row &solution) {
        if (!feasible && !prepare())
            return false;
        Row cost(columns);
        std::copy(objective.begin(), objective.end(), cost.begin());
        if (!optimize(cost))
            return false;
        solution.assign(objective.size(), 0);
        for (size_t i = 0; i < rows.size(); i++)
            if (basic[i] < solution.size())
                solution[basic[i]] = rows[i].back();
        return true;
    }
};
struct Equation {
    Terms terms;
    int relation;
    double constant, priority;
};
class System {
    size_t variables = 0;
#if defined(__APPLE__) && defined(__aarch64__)
    std::vector<EquationView> equations;
    Terms coefficients;
#endif
    std::vector<Bound> bounds;
    Priorities tiers;
  public:
    System() = default;
    System(size_t count, std::vector<Bound> rows, Priorities priorities)
        : variables(count), bounds(std::move(rows)), tiers(std::move(priorities)) {}
    size_t variable() {
        return variables++;
    }
    void add(Equation eq) {
        const size_t error = eq.priority < 1000 ? variable() : SIZE_MAX;
#if defined(__APPLE__) && defined(__aarch64__)
        equations.push_back({coefficients.size(), eq.terms.size(), error, eq.relation, eq.constant, eq.priority});
        coefficients.insert(coefficients.end(), eq.terms.begin(), eq.terms.end());
#else
        addBounds(std::move(eq), error);
#endif
    }
    void addBounds(Equation eq, size_t error) {
        const bool soft = error != SIZE_MAX;
        if (soft) tiers[eq.priority].push_back(error);
        auto bound = [&](Terms terms, double sign) {
            if (sign < 0)
                for (auto &t : terms) t.coefficient = -t.coefficient;
            if (soft)
                terms.emplace_back(error, -1);
            bounds.push_back({std::move(terms), sign * eq.constant});
        };
        if (eq.relation == 0) bound(eq.terms, 1);
        bound(std::move(eq.terms), eq.relation < 0 ? 1 : -1);
    }
    bool operator==(const System &other) const {
#if defined(__APPLE__) && defined(__aarch64__)
        return variables == other.variables && equations == other.equations && coefficients == other.coefficients;
#else
        return variables == other.variables && bounds == other.bounds && tiers == other.tiers;
#endif
    }
    bool solve(Row &values) const {
#if defined(__APPLE__) && defined(__aarch64__)
        values.resize(variables);
        const int result = mine_host_arm64_layout_equations(variables, equations.data(), equations.size(),
                                                            coefficients.data(), coefficients.size(), values.data());
        if (result >= 0) return result != 0;
        System local(variables, {}, {});
        for (const auto &row : equations) {
            auto first = coefficients.begin() + row.first;
            local.addBounds({Terms(first, first + row.count), int(row.relation), row.constant, row.priority}, row.error);
        }
        return local.solveLocal(values);
#else
        return solveLocal(values);
#endif
    }
    System requiredOnly() const {
        System result;
        result.variables = variables;
#if defined(__APPLE__) && defined(__aarch64__)
        for (const auto &row : equations) {
            if (row.error != SIZE_MAX) continue;
            auto required = row;
            required.first = result.coefficients.size();
            result.equations.push_back(required);
            auto first = coefficients.begin() + row.first;
            result.coefficients.insert(result.coefficients.end(), first, first + row.count);
        }
#else
        // Soft rows have an unbounded nonnegative error variable, so they
        // cannot make the required constraints infeasible.
        std::vector<bool> errors(variables);
        for (const auto &[priority, indices] : tiers)
            for (size_t error : indices) errors[error] = true;
        for (const auto &bound : bounds)
            if (std::none_of(bound.terms.begin(), bound.terms.end(),
                             [&](const Term &term) { return errors[term.variable]; }))
                result.bounds.push_back(bound);
#endif
        return result;
    }
    bool solveLocal(Row &values) const {
        // Independent constraint components also have independent priority
        // minima. Keep their original variable/row ordering, but avoid storing
        // and pivoting the zero blocks between them in one dense tableau.
        if (variables < 64)
            return solveTableau(values);
        std::vector<size_t> parents(variables), touched;
        std::vector<double> coefficients(variables);
        std::vector<bool> visited(variables);
        std::vector<Terms> normalized;
        normalized.reserve(bounds.size());
        for (size_t i = 0; i < variables; ++i) parents[i] = i;
        auto root = [&](size_t v) {
            while (v != parents[v]) {
                parents[v] = parents[parents[v]];
                v = parents[v];
            }
            return v;
        };
        for (const auto &bound : bounds) {
            touched.clear();
            for (auto [v, coefficient] : bound.terms) {
                if (!visited[v]) { visited[v] = true; touched.push_back(v); }
                coefficients[v] += coefficient;
            }
            Terms terms;
            terms.reserve(touched.size());
            size_t first = SIZE_MAX;
            for (size_t v : touched) {
                double coefficient = coefficients[v];
                coefficients[v] = 0;
                visited[v] = false;
                if (coefficient == 0) continue;
                terms.emplace_back(v, coefficient);
                size_t next = root(v);
                if (first == SIZE_MAX) first = next;
                else parents[next] = first;
            }
            normalized.push_back(std::move(terms));
        }
        struct Component { size_t count = 0; std::vector<Bound> rows; Priorities tiers; };
        std::vector<Component> parts;
        std::vector<size_t> components(variables, SIZE_MAX), offsets(variables), indices(variables);
        for (size_t i = 0; i < variables; ++i) {
            size_t representative = root(i);
            if (components[representative] == SIZE_MAX) {
                components[representative] = parts.size();
                parts.emplace_back();
            }
            indices[i] = components[representative];
            offsets[i] = parts[indices[i]].count++;
        }
        if (parts.size() == 1)
            return solveTableau(values);
        for (size_t i = 0; i < bounds.size(); ++i) {
            Terms terms = std::move(normalized[i]);
            // Constant-only rows keep the same feasibility checks in a tableau.
            size_t part = terms.empty() ? 0 : indices[terms.front().variable];
            for (auto &term : terms) term.variable = offsets[term.variable];
            parts[part].rows.push_back({std::move(terms), bounds[i].limit});
        }
        PriorityComponentCounts priorityComponents;
        for (const auto &[priority, errors] : tiers) {
            std::vector<bool> present(parts.size());
            for (size_t error : errors) {
                size_t part = indices[error];
                parts[part].tiers[priority].push_back(offsets[error]);
                present[part] = true;
            }
            priorityComponents[priority] = std::count(present.begin(), present.end(), true);
        }
        std::vector<Row> results(parts.size());
        for (size_t i = 0; i < parts.size(); ++i) {
            auto &part = parts[i];
            // Only components participating in a priority share its slack.
            // Unconstrained variables and unrelated priorities must not shrink it.
            if (!System(part.count, std::move(part.rows), std::move(part.tiers)).solveTableau(results[i], &priorityComponents))
                return false;
        }
        values.resize(variables);
        for (size_t i = 0; i < variables; ++i) values[i] = results[indices[i]][offsets[i]];
        return true;
    }
    bool solveTableau(Row &values, const PriorityComponentCounts *componentCounts = nullptr) const {
        if (tiers.empty())
            return Tableau(variables, bounds).solve(Row(variables), values);
        Tableau tableau(variables, bounds);
        for (auto &[priority, errors] : tiers) {
            Row objective(variables);
            for (size_t i : errors)
                objective[i] = -1;
            if (!tableau.solve(objective, values))
                return false;
            if (priority == tiers.rbegin()->first)
                return true;
            Bound freeze{{}, componentCounts ? 1e-8 / componentCounts->at(priority) : 1e-8};
            for (size_t i : errors) {
                freeze.terms.emplace_back(i, 1);
                freeze.limit += std::max(0.0, values[i]);
            }
            if (!tableau.restrict(freeze))
                return false;
        }
        return true;
    }

};
} // namespace mine::layout
